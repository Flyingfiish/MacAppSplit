import XCTest
@testable import MacAppSplitDesktop

final class WakeRecoveryTests: XCTestCase {
    private func advance(_ sample: inout WakeRecovery.Sample, awake: Duration, asleep: Duration = .zero) {
        sample.continuous = sample.continuous.advanced(by: awake + asleep)
        sample.awake = sample.awake.advanced(by: awake)
    }

    func testMissedNotificationAndLateDuplicatesProduceOneRebuild() {
        var now = WakeRecovery.Sample()
        var recovery = WakeRecovery(at: now)
        advance(&now, awake: .seconds(1), asleep: .seconds(28_800))
        XCTAssertFalse(recovery.takeRebuild(at: now))
        XCTAssertTrue(recovery.pending)
        advance(&now, awake: .seconds(1))
        recovery.didWake(at: now)
        XCTAssertFalse(recovery.takeRebuild(at: now))
        advance(&now, awake: .seconds(1))
        XCTAssertTrue(recovery.takeRebuild(at: now))
        recovery.didWake(at: now)
        XCTAssertFalse(recovery.pending)
        advance(&now, awake: .seconds(3))
        XCTAssertFalse(recovery.takeRebuild(at: now))
        advance(&now, awake: .zero, asleep: .seconds(10))
        recovery.didWake(at: now)
        advance(&now, awake: .seconds(3))
        XCTAssertTrue(recovery.takeRebuild(at: now))
    }

    func testNotificationAloneAndSleepDuringRecovery() {
        var now = WakeRecovery.Sample()
        var recovery = WakeRecovery(at: now)
        recovery.didWake(at: now)
        XCTAssertTrue(recovery.pending)
        advance(&now, awake: .seconds(3), asleep: .seconds(300))
        XCTAssertFalse(recovery.takeRebuild(at: now))
        advance(&now, awake: .seconds(3))
        XCTAssertTrue(recovery.takeRebuild(at: now))
        XCTAssertFalse(recovery.pending)
    }

    func testSlowAwakeCallsNeverRebuildAndManualRequestIsOneShot() {
        var now = WakeRecovery.Sample()
        var recovery = WakeRecovery(at: now)
        for _ in 0..<50 {
            advance(&now, awake: .seconds(15))
            XCTAssertFalse(recovery.takeRebuild(at: now))
            XCTAssertFalse(recovery.pending)
        }
        recovery.requestNow()
        XCTAssertTrue(recovery.takeRebuild(at: now))
        XCTAssertFalse(recovery.takeRebuild(at: now))
    }
}
