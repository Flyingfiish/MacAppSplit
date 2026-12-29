import AppKit
import SwiftUI
import MacAppSplitCore
import MacAppSplitDesktop

private let controlTint = Color(red: 0.0, green: 0.46, blue: 0.43)
private let accent = Color(nsColor: NSColor(name: nil) { appearance in
    if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
        return NSColor(srgbRed: 0.37, green: 0.84, blue: 0.76, alpha: 1)
    }
    return NSColor(srgbRed: 0, green: 0.43, blue: 0.40, alpha: 1)
})

struct MainView: View {
    @ObservedObject var model: AppModel
    @State private var showHelp = false
    @State private var confirmingReset = false

    var body: some View {
        VStack(spacing: 0) {
            RouteHeader(model: model)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text(L("Прямое подключение", "Direct connections")).font(.title3.bold())
                    Spacer()
                    Picker("", selection: $model.selectedOnly) {
                        Text(L("Все", "All")).tag(false)
                        Text(L("Выбрано · \(model.selected.count)", "Selected · \(model.selected.count)")).tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .accessibilityLabel(L("Фильтр приложений", "App filter"))
                }
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField(L("Поиск по названию или идентификатору", "Search by app name or bundle ID"),
                                  text: $model.search)
                            .textFieldStyle(.plain)
                        if !model.search.isEmpty {
                            Button { model.search = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }.buttonStyle(.plain).help(L("Очистить", "Clear"))
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(.quaternary.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
                    Button { model.browse() } label: {
                        Label(L("Добавить", "Add App"), systemImage: "plus")
                    }
                    .controlSize(.large)
                    .disabled(model.busy || model.scanning)
                    Button { model.reload() } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .controlSize(.large)
                    .disabled(model.busy || model.scanning)
                    .help(L("Обновить список и статус Tailscale (⌘R)", "Refresh apps and Tailscale status (⌘R)"))
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)

            let visible = model.visible
            if visible.isEmpty {
                Spacer()
                if model.scanning {
                    ProgressView().controlSize(.small)
                } else {
                    ContentUnavailableView(
                        model.search.isEmpty ? L("Нет приложений", "No apps") : L("Ничего не найдено", "No matches"),
                        systemImage: "square.grid.2x2",
                        description: Text(L("Проверь фильтр или добавь приложение вручную.",
                                            "Check the filter or add an app manually."))
                    )
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visible) { app in
                            AppRow(app: app, selected: Binding(
                                get: { model.isSelected(app) },
                                set: { model.select(app, $0) }
                            ))
                            .disabled(model.busy || model.scanning)
                            if app.id != visible.last?.id { Divider().padding(.leading, 60) }
                        }
                    }
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.08)))
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
                }
                .id(model.selectedOnly)
            }
            Divider()
            HStack(spacing: 10) {
                Button { showHelp = true } label: {
                    Label(L("Как это работает", "How it works"), systemImage: "questionmark.circle")
                }
                .buttonStyle(.link)
                .popover(isPresented: $showHelp) { HelpView() }
                Spacer()
                Button(L("Снять все", "Clear selection")) { confirmingReset = true }
                    .buttonStyle(.borderless)
                    .disabled(model.selected.isEmpty || model.busy || model.scanning)
                    .confirmationDialog(L("Снять все исключения?", "Remove all exceptions?"),
                                        isPresented: $confirmingReset) {
                        Button(L("Снять все", "Clear selection"), role: .destructive) { model.reset() }
                    }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 620, minHeight: 510)
        .tint(accent)
        .alert("MacAppSplit", isPresented: Binding(
            get: { model.warning != nil }, set: { if !$0 { model.warning = nil } }
        )) {
            Button("OK") { model.warning = nil }
        } message: { Text(model.warning ?? "") }
    }
}

private struct RouteHeader: View {
    @ObservedObject var model: AppModel
    private var color: Color {
        if model.blocked || model.reading?.ready == false { return .orange }
        return model.running ? accent : Color(nsColor: .secondaryLabelColor)
    }

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 15).fill(color.opacity(0.13))
                if model.busy || model.syncing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: model.blocked ? "exclamationmark.shield" : "arrow.triangle.branch")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(color)
                }
            }
            .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(verbatim: "Exit Node · " + (model.exitName ?? L("не выбран", "none")))
                        .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Text(model.heading).font(.system(size: 21, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.86)
                Text(model.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button { model.toggle() } label: {
                Label(model.actionTitle, systemImage: model.running ? "stop.fill" : "power")
                    .frame(minWidth: 100)
            }
            .disabled(!model.ready)
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(model.running ? Color(nsColor: .systemGray) : controlTint)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 21)
        .background(LinearGradient(colors: [color.opacity(0.07), .clear], startPoint: .leading, endPoint: .trailing))
    }
}

private struct AppRow: View {
    let app: InstalledApp
    @Binding var selected: Bool
    @State private var icon: NSImage?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if let icon {
                    Image(nsImage: icon).resizable().interpolation(.high)
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accent.opacity(0.13))
                        .overlay(Text(verbatim: String(app.name.prefix(1)).uppercased())
                            .font(.system(size: 16, weight: .semibold)).foregroundStyle(accent))
                        .padding(2)
                }
            }
            .frame(width: 36, height: 36)
            .accessibilityHidden(true)
            .task(id: app.path) {
                guard icon == nil, let data = await AppIcons.shared.thumbnail(for: app),
                      !Task.isCancelled else { return }
                icon = NSImage(data: data)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: app.name).font(.body.weight(.medium)).lineLimit(1)
                Text(verbatim: app.bundleID).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(selected ? L("Напрямую", "Direct") : "Exit Node")
                .font(.callout.weight(selected ? .medium : .regular))
                .foregroundStyle(selected ? accent : Color(nsColor: .secondaryLabelColor))
            Toggle(L("Напрямую", "Direct") + " · " + app.name, isOn: $selected)
                .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(controlTint)
        }
        .padding(.horizontal, 14)
        .frame(height: 58)
        .help(app.path)
        .background(selected ? accent.opacity(0.05) : .clear)
    }
}

private struct HelpView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("MacAppSplit").font(.title2.bold())
            Label(L("Выбери Exit Node в Tailscale. Отметь здесь приложения, которые должны выходить напрямую, и включи сеанс.",
                    "Select an exit node in Tailscale. Choose apps that should connect directly, then enable the session."),
                  systemImage: "arrow.triangle.branch")
            Label(L("macOS запросит права администратора на сеанс. Окно можно закрыть. Выход из приложения остановит сеанс.",
                    "macOS asks for administrator access for one session. Close the window to keep routing. Quit to stop."),
                  systemImage: "lock")
            Label(L("DNS и локальные сети остаются под управлением системы. Общие процессы WebKit могут идти через Exit Node.",
                    "DNS and local routes stay with the system. Shared WebKit processes may use the exit node."),
                  systemImage: "network")
            Label(L("При изменении правил соединения могут прерваться. После остановки движка блокировка не действует.",
                    "Rule changes may interrupt connections. Blocking ends when the engine stops."),
                  systemImage: "info.circle")
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .padding(22)
        .frame(width: 390)
    }
}
