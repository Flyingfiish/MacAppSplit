import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers
import MacAppSplitCore
import MacAppSplitDesktop

func L(_ ru: String, _ en: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("ru") == true ? ru : en
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var apps: [InstalledApp] = []
    @Published private(set) var selected: [String: String] = [:]
    @Published private(set) var state: SessionState = .stopped
    @Published private(set) var reading: Reading?
    @Published private(set) var busy = false
    @Published private(set) var syncing = false
    @Published private(set) var recovering = false
    @Published private(set) var scanning = false
    @Published var warning: String?
    @Published var search = ""
    @Published var selectedOnly = false

    private let client: any SessionServicing
    private let preferences: UserDefaults
    private let defaultsKey = "directAppBundleIDsByPath"
    private var started = false
    private var refreshing = false
    private var pendingRefresh = false
    private var debounce: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private var wakeObserver: AnyCancellable?
    private var wake = WakeRecovery()
    private var activity: NSObjectProtocol?
    private var generation = 0

    init() {
        preferences = .standard
        client = SessionClient()
        observeWake(on: NSWorkspace.shared.notificationCenter)
    }

    // The model lives as long as the menu bar app, even with no open windows.
    private func observeWake(on center: NotificationCenter) {
        wakeObserver = center.publisher(for: NSWorkspace.didWakeNotification).sink { [weak self] _ in
            Task { @MainActor in
                guard let self, self.running, !self.busy else { return }
                self.wake.didWake()
                self.refresh()
            }
        }
    }

    #if DEBUG
    // Test data is injected into the view model only. The release executable has no demo mode.
    init(testApps: [InstalledApp], selection: [String: String], reading: Reading,
         session: SessionState, preferences: UserDefaults, client: any SessionServicing = SessionClient(),
         notifications: NotificationCenter? = nil) {
        self.client = client
        self.preferences = preferences
        self.apps = testApps
        self.selected = selection
        self.reading = reading
        self.state = session
        self.started = true
        if let notifications { observeWake(on: notifications) }
    }
    #endif

    var running: Bool {
        switch state {
        case .active, .blocked: true
        default: false
        }
    }

    var blocked: Bool { state == .blocked }

    var ready: Bool {
        !busy && (running || (reading?.ready == true && !selected.isEmpty && !scanning))
    }

    var exitName: String? {
        if case .connected(_, let name) = reading?.status { return name }
        return nil
    }

    var visible: [InstalledApp] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return apps.filter { app in
            (!selectedOnly || isSelected(app)) &&
            (term.isEmpty || app.name.localizedCaseInsensitiveContains(term) ||
             app.bundleID.localizedCaseInsensitiveContains(term))
        }
    }

    func isSelected(_ app: InstalledApp) -> Bool { selected[app.path] == app.bundleID }

    func load() {
        guard !started else { return }
        started = true
        let saved = preferences.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
        if saved.count <= Exceptions.limit {
            selected = saved.filter { Exceptions.accepts($0.key) && !$0.value.isEmpty }
        }
        reload()
    }

    func reload() {
        guard !busy, !scanning else { return }
        scanning = true
        let paths = Array(selected.keys)
        Task {
            let catalog = await Task.detached(priority: .userInitiated) {
                var result = AppCatalog.scan()
                let existing = Set(result.map(\.path))
                result += paths.filter { !existing.contains($0) }.compactMap { AppCatalog.app(at: $0) }
                return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            }.value
            apps = catalog
            scanning = false
            let previous = selected.count
            selected = selected.filter { path, id in
                catalog.contains { $0.path == path && $0.bundleID == id }
            }
            if selected.count != previous {
                save()
                warning = L("Исключения для отсутствующих или заменённых приложений удалены.",
                            "Exceptions for missing or replaced apps were removed.")
            }
            refresh()
        }
    }

    private func save() {
        if selected.isEmpty { preferences.removeObject(forKey: defaultsKey) }
        else { preferences.set(selected, forKey: defaultsKey) }
        guard running else { return }
        syncing = true
        debounce?.cancel()
        debounce = Task {
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            refresh()
        }
    }

    func select(_ app: InstalledApp, _ enable: Bool) {
        guard !busy, !scanning else { return }
        if enable {
            guard selected.count < Exceptions.limit || isSelected(app) else {
                warning = L("Можно выбрать до 100 приложений.", "You can choose up to 100 apps.")
                return
            }
            selected[app.path] = app.bundleID
        } else {
            selected.removeValue(forKey: app.path)
        }
        save()
    }

    func reset() {
        guard !busy, !scanning else { return }
        selected.removeAll()
        selectedOnly = false
        save()
    }

    func browse() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = L("Добавить", "Add")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let app = AppCatalog.app(at: url.path) else {
            warning = L("Выбери приложение из папки «Программы». Ссылки и вложенные пакеты не поддерживаются.",
                        "Choose an app in Applications. Aliases and nested bundles are unsupported.")
            return
        }
        if !apps.contains(where: { $0.path == app.path }) {
            apps.append(app)
            apps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        select(app, true)
        search = ""
        selectedOnly = true
    }

    func toggle() {
        guard ready else { return }
        busy = true
        generation += 1
        debounce?.cancel()
        heartbeat?.cancel()
        pendingRefresh = false
        wake = WakeRecovery()
        recovering = false
        if running {
            Task {
                let result = await client.stop()
                finish(result)
                busy = false
            }
        } else if let id = reading?.status.identity {
            let paths = Array(selected.keys)
            Task {
                let result = await client.refresh(apps: paths, activating: id, rebuildTunnel: false)
                reading = result.reading
                finish(result.state)
                busy = false
                if running {
                    wake = WakeRecovery()
                    activity = ProcessInfo.processInfo.beginActivity(
                        options: .userInitiatedAllowingIdleSystemSleep, reason: "MacAppSplit routing"
                    )
                    heartbeat = Task { [weak self] in
                        while !Task.isCancelled {
                            do { try await Task.sleep(for: .seconds(3)) } catch { return }
                            guard let self, self.running else { return }
                            self.refresh()
                        }
                    }
                }
            }
        } else {
            busy = false
        }
    }

    func restoreConnection() {
        guard running, !busy, !recovering else { return }
        wake.requestNow()
        recovering = true
        refresh()
    }

    func refresh() {
        guard !busy else { return }
        guard !refreshing else { pendingRefresh = true; return }
        refreshing = true
        let token = generation
        let paths = Array(selected.keys)
        let rebuild = running && wake.takeRebuild()
        recovering = running && (rebuild || wake.pending)
        Task {
            let result = await client.refresh(apps: paths, activating: nil, rebuildTunnel: rebuild)
            refreshing = false
            if token == generation {
                reading = result.reading
                if running {
                    finish(result.state)
                    recovering = running && wake.pending
                    if paths.sorted() != selected.keys.sorted() { syncing = true; pendingRefresh = true }
                }
            }
            if pendingRefresh {
                pendingRefresh = false
                refresh()
            }
        }
    }

    private func finish(_ newState: SessionState) {
        state = newState
        syncing = false
        if !running {
            heartbeat?.cancel()
            wake = WakeRecovery()
            recovering = false
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
        }
        if case .failed(let reason) = newState {
            warning = reason.message
        }
    }
}
