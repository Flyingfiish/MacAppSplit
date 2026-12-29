import AppKit
import SwiftUI
import MacAppSplitCore
import MacAppSplitDesktop

private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct MacAppSplitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("MacAppSplit", id: "main") {
            MainView(model: model)
                .onAppear { model.load() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    if model.reading != nil { model.refresh() }
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
                    if model.running { model.refresh() }
                }
        }
        .defaultSize(width: 710, height: 650)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(L("Добавить приложение…", "Add App…")) { model.browse() }
                    .keyboardShortcut("o")
                    .disabled(model.busy || model.scanning)
                Button(L("Обновить список", "Refresh Apps")) { model.reload() }
                    .keyboardShortcut("r")
                    .disabled(model.busy || model.scanning)
            }
        }

        MenuBarExtra {
            TrayMenu(model: model)
        } label: {
            Image(systemName: model.blocked ? "exclamationmark.shield.fill" :
                   model.running ? "arrow.triangle.branch" : "arrow.triangle.turn.up.right.diamond")
                .accessibilityLabel("MacAppSplit")
        }
    }
}

private struct TrayMenu: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    private func showWindow() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    var body: some View {
        Text(model.heading)
        if let name = model.exitName { Text("Exit Node · \(name)") }
        Text(L("Выбрано приложений · \(model.selected.count)", "Selected apps · \(model.selected.count)"))
        Divider()
        Button(model.actionTitle) {
            if !model.running { showWindow() }
            model.toggle()
        }
        .disabled(!model.ready)
        Button(L("Открыть MacAppSplit", "Open MacAppSplit")) {
            showWindow()
            model.refresh()
        }
        Divider()
        Button(model.running ? L("Остановить и выйти", "Stop and Quit") : L("Выйти", "Quit")) {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
