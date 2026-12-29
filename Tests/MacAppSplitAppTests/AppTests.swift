#if DEBUG
import AppKit
import SwiftUI
import XCTest
import MacAppSplitCore
import MacAppSplitDesktop
@testable import MacAppSplit

final class AppTests: XCTestCase {
    @MainActor
    func testSelectionSearchAndReset() async throws {
        let suite = "MacAppSplit-Tests-" + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let data = exampleModel(preferences: preferences)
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
}
#endif
