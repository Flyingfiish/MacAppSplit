// A normal AppKit event loop for rendering SwiftUI. No CLI, admin dialog or screen capture.
import AppKit
import SwiftUI
import MacAppSplitCore

private func logPreview(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

@main
@MainActor
private struct PreviewApp {
    static func main() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 40) {
            logPreview("Preview renderer timed out")
            exit(2)
        }
        logPreview("Preparing AppKit")
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = PreviewDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class PreviewDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        logPreview("AppKit ready")
        Task {
            do {
                try await renderWindows()
                exit(0)
            } catch {
                logPreview("Cannot render preview \(error)")
                exit(1)
            }
        }
    }

    private func renderWindows() async throws {
        let suite = "MacAppSplit-Preview-" + UUID().uuidString
        guard let preferences = UserDefaults(suiteName: suite),
              let location = ProcessInfo.processInfo.environment["MACAPPSPLIT_PREVIEW_DIR"] else {
            throw CocoaError(.fileNoSuchFile)
        }
        defer { preferences.removePersistentDomain(forName: suite) }
        let directory = URL(fileURLWithPath: location, isDirectory: true)
        for (name, mode, state, width, height) in [
            ("light", NSAppearance.Name.aqua, SessionState.active(tunnel: "utun5", physical: "en0"), 710, 650),
            ("dark", .darkAqua, .stopped, 710, 650), ("blocked", .aqua, .blocked, 620, 510)
        ] {
            logPreview("Preparing \(name) window")
            let data = exampleModel(state, preferences: preferences)
            let rect = NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
            logPreview("Creating the AppKit window")
            let window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "MacAppSplit"
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: mode)
            logPreview("Creating the SwiftUI view")
            let view = NSHostingView(rootView: MainView(model: data)
                .frame(width: rect.width, height: rect.height))
            view.sizingOptions = []
            view.frame = rect
            logPreview("Attaching the view")
            window.contentView = view
            window.center()
            logPreview("Showing the window")
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            defer { window.close() }
            logPreview("Waiting for \(name) layout")
            try await Task.sleep(for: .milliseconds(500))
            view.layoutSubtreeIfNeeded()
            window.display()
            logPreview("Drawing \(name) at \(view.bounds.size)")
            guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw CocoaError(.fileWriteUnknown)
            }
            view.cacheDisplay(in: view.bounds, to: image)
            guard let png = image.representation(using: .png, properties: [:]), png.count > 5_000 else {
                throw CocoaError(.fileWriteUnknown)
            }
            try png.write(to: directory.appendingPathComponent("MacAppSplit-\(name).png"))
            logPreview("Saved \(name) preview")
        }
    }
}
