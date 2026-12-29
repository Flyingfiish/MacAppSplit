#if DEBUG
import AppKit
import SwiftUI
import XCTest
import MacAppSplitCore
import MacAppSplitDesktop
@testable import MacAppSplit

final class AppTests: XCTestCase {
    func testTransparentIconFallsBackToInitial() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8,
                                             bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let bounds = CGRect(x: 0, y: 0, width: 16, height: 16)
        context.clear(bounds)
        XCTAssertFalse(AppIcons.hasArtwork(try XCTUnwrap(context.makeImage())))
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(bounds)
        XCTAssertTrue(AppIcons.hasArtwork(try XCTUnwrap(context.makeImage())))
    }

    @MainActor
    func testBundleIconIsLocalAndBounded() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString + ".app", isDirectory: true)
        let contents = folder.appendingPathComponent("Contents", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let app = InstalledApp(path: folder.path, name: "Fixture", bundleID: "com.example.IconFixture")
        let info = ["CFBundleIdentifier": app.bundleID, "CFBundlePackageType": "APPL",
                    "CFBundleName": app.name, "CFBundleIconFile": "Fixture.icns"]
        try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let png = try Data(contentsOf: root.appendingPathComponent("Resources/AppIcon.png"))
        func length(_ size: Int) -> Data {
            var big = UInt32(size).bigEndian
            return withUnsafeBytes(of: &big) { Data($0) }
        }
        // A single 1024px PNG representation in an ICNS container.
        var image = Data("icns".utf8)
        image.append(length(png.count + 16))
        image.append(Data("ic10".utf8))
        image.append(length(png.count + 8))
        image.append(png)
        let icon = resources.appendingPathComponent("Fixture.icns")
        try image.write(to: icon)
        XCTAssertEqual(AppIcons.iconFile("Fixture", in: resources), icon)
        XCTAssertNil(AppIcons.iconFile("../Fixture", in: resources))
        let link = resources.appendingPathComponent("Alias.icns")
        try fm.createSymbolicLink(at: link, withDestinationURL: icon)
        XCTAssertNil(AppIcons.iconFile("Alias", in: resources))
        let data = await AppIcons.shared.thumbnail(for: app)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(data)))
        XCTAssertLessThanOrEqual(bitmap.pixelsWide, 96)
        XCTAssertEqual(bitmap.pixelsWide, bitmap.pixelsHigh)
        let other = InstalledApp(path: folder.path, name: app.name, bundleID: "com.example.Other")
        let mismatch = await AppIcons.shared.thumbnail(for: other)
        XCTAssertNil(mismatch)
    }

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
