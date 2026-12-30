#if DEBUG
import AppKit
import XCTest
import MacAppSplitCore
@testable import MacAppSplit

private actor RecordingSession: SessionServicing {
    let reading: Reading
    private(set) var requests = [RoutingRequest]()
    private(set) var stops = 0

    init(_ reading: Reading) { self.reading = reading }

    func refresh(apps: [String], activating identity: ExitIdentity?, rebuildTunnel: Bool) -> Refresh {
        requests.append(.init(identity: identity, applications: apps.sorted(), rebuildTunnel: rebuildTunnel))
        return Refresh(reading: reading, state: .active(tunnel: "utun5", physical: "en0"))
    }

    func stop() -> SessionState {
        stops += 1
        return .stopped
    }
}

final class WakeTests: XCTestCase {
    @MainActor
    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(9))
        while !condition() {
            guard ContinuousClock.now < deadline else { throw SessionFailure.interrupted }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @MainActor
    func testWakeFromMenuBarOnlyUsesExistingGrantAndOneHeartbeatRebuild() async throws {
        let suite = "MacAppSplit-Tests-" + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let reading = try XCTUnwrap(exampleModel(preferences: prefs).reading)
        let client = RecordingSession(reading)
        let center = NotificationCenter()
        // No Window, MainView or real network. Exercise the app observer and real heartbeat.
        let model = exampleModel(preferences: prefs, client: client, notifications: center)
        model.toggle()
        try await waitFor { model.running && !model.busy }
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        try await waitFor { model.recovering }
        try await waitFor { !model.recovering }
        let requests = await client.requests
        XCTAssertEqual(requests.compactMap(\.identity), [try XCTUnwrap(reading.status.identity)])
        XCTAssertEqual(requests.filter(\.rebuildTunnel).count, 1)
        XCTAssertEqual(requests.last?.rebuildTunnel, true)
        XCTAssertTrue(requests.allSatisfy { $0.applications == model.selected.keys.sorted() })
        XCTAssertTrue(model.running)
        model.toggle()
        try await waitFor { !model.busy }
        XCTAssertEqual(model.state, .stopped)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        model.restoreConnection()
        try await Task.sleep(for: .milliseconds(80))
        let afterStop = await client.requests
        let stops = await client.stops
        XCTAssertEqual(afterStop, requests)
        XCTAssertEqual(stops, 1)
    }

    @MainActor
    func testManualRestoreQueuedWhileRefreshIsRunning() async throws {
        let suite = "MacAppSplit-Tests-" + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let client = RecordingSession(try XCTUnwrap(exampleModel(preferences: prefs).reading))
        let model = exampleModel(.active(tunnel: "utun5", physical: "en0"), preferences: prefs, client: client)
        model.refresh()
        model.restoreConnection()
        model.restoreConnection()
        XCTAssertTrue(model.recovering)
        try await waitFor { !model.recovering }
        let requests = await client.requests
        XCTAssertEqual(requests.map(\.rebuildTunnel), [false, true])
        XCTAssertTrue(requests.compactMap(\.identity).isEmpty)
    }
}
#endif
