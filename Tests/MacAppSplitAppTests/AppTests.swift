#if DEBUG
import AppKit
import SwiftUI
import XCTest
import MacAppSplitCore
import MacAppSplitDesktop
@testable import MacAppSplit

final class AppTests: XCTestCase {
    @MainActor
    private func model(_ state: SessionState = .stopped, preferences: UserDefaults) -> AppModel {
        let examples = [
            ("Books", "com.apple.iBooksX"), ("Calendar", "com.apple.iCal"),
            ("FaceTime", "com.apple.FaceTime"), ("Mail", "com.apple.mail"),
            ("Maps", "com.apple.Maps"), ("Messages", "com.apple.MobileSMS"),
            ("Music", "com.apple.Music"), ("Notes", "com.apple.Notes"),
            ("Photos", "com.apple.Photos"), ("Preview", "com.apple.Preview")
        ].map { name, id in
            InstalledApp(path: "/System/Applications/\(name).app", name: name, bundleID: id)
        }
        let selected = Dictionary(uniqueKeysWithValues: [examples[2], examples[4]].map { ($0.path, $0.bundleID) })
        let id = ExitIdentity(localID: "example-device", exitID: "example-gateway", address: "100.72.6.1")
        let network = NetworkState(addresses: [.init("en0", "192.168.10.5"), .init("utun5", id.address)],
                                   routedInterfaces: ["en0"])
        return AppModel(testApps: examples, selection: selected,
                        reading: .init(status: .connected(id, "home-gateway"), network: network),
                        session: state, preferences: preferences)
    }

    @MainActor
    func testSelectionSearchAndReset() async throws {
        let suite = "MacAppSplit-Tests-" + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let data = model(preferences: preferences)
        XCTAssertTrue(data.ready)
        XCTAssertFalse(data.running)
        data.selectedOnly = true
        XCTAssertEqual(data.visible.map(\.name), ["FaceTime", "Maps"])
        data.search = "  MAPS "
        XCTAssertEqual(data.visible.map(\.name), ["Maps"])
        data.select(data.apps[4], false)
        XCTAssertTrue(data.visible.isEmpty)
        data.search = ""
        data.selectedOnly = false
        data.select(data.apps[3], true)
        XCTAssertEqual(data.selected.count, 2)
        XCTAssertEqual(preferences.dictionary(forKey: "directAppBundleIDsByPath") as? [String: String], data.selected)
        data.reset()
        XCTAssertTrue(data.selected.isEmpty)
        XCTAssertNil(preferences.object(forKey: "directAppBundleIDsByPath"))
        XCTAssertFalse(data.ready)
    }

    @MainActor
    func testAppSymbols() async {
        for symbol in ["arrow.triangle.branch", "arrow.triangle.turn.up.right.diamond", "exclamationmark.shield.fill",
                       "stop.fill", "power", "arrow.clockwise", "square.grid.2x2", "questionmark.circle"] {
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), symbol)
        }
    }

    /// The CI preview uses only the fixtures above. No Tailscale CLI, admin dialog or traffic.
    @MainActor
    func testRenderPreview() async throws {
        guard let location = ProcessInfo.processInfo.environment["MACAPPSPLIT_PREVIEW_DIR"] else {
            throw XCTSkip("Set MACAPPSPLIT_PREVIEW_DIR to render example windows on macOS")
        }
        let directory = URL(fileURLWithPath: location, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let suite = "MacAppSplit-Tests-" + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }

        for (name, mode, state, width, height) in [
            ("light", NSAppearance.Name.aqua, SessionState.active(tunnel: "utun5", physical: "en0"), 710, 650),
            ("dark", .darkAqua, .stopped, 710, 650), ("blocked", .aqua, .blocked, 620, 510)
        ] {
            let data = model(state, preferences: preferences)
            let rect = NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
            let window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "MacAppSplit"
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: mode)
            let view = NSHostingView(rootView: MainView(model: data))
            view.frame = rect
            window.contentView = view
            window.orderFront(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(350))
            view.layoutSubtreeIfNeeded()
            window.display()
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let png = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 5_000)
            try png.write(to: directory.appendingPathComponent("MacAppSplit-\(name).png"))
        }
    }
}
#endif
