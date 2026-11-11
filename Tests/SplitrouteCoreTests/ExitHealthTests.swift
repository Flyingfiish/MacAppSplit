import Testing
@testable import SplitrouteCore

/// Когда выход считается неотвечающим: ложная тревога уводит программы с рабочего VPN.
struct ExitHealthTests {
    func tracker(rounds: [HealthProbe], countDead: Bool = true) -> ExitHealthTracker {
        var t = ExitHealthTracker()
        for r in rounds { t.update(["vpn": r], countDead: countDead) }
        return t
    }

    @Test func downOnlyAfterThreeFailures() {
        #expect(tracker(rounds: [.dead, .dead]).down.isEmpty)
        #expect(tracker(rounds: [.dead, .dead, .dead]).down == ["vpn"])
    }

    @Test func successResetsFailures() {
        #expect(tracker(rounds: [.dead, .dead, .alive(90), .dead, .dead]).down.isEmpty)
    }

    @Test func unknownChangesNothing() {
        #expect(tracker(rounds: [.dead, .dead, .unknown, .unknown]).down.isEmpty)
        #expect(tracker(rounds: [.dead, .dead, .unknown, .dead]).down == ["vpn"])
        // Ядро перезагружается — неотвечающий выход таким и остаётся.
        #expect(tracker(rounds: [.dead, .dead, .dead, .unknown]).down == ["vpn"])
    }

    @Test func noNetworkRoundDoesNotCount() {
        #expect(tracker(rounds: [.dead, .dead, .dead, .dead], countDead: false).down.isEmpty)
    }

    @Test func aliveCountsEvenWithoutCountingDead() {
        var t = tracker(rounds: [.dead, .dead, .dead])
        t.update(["vpn": .alive(50)], countDead: false)
        t.update(["vpn": .alive(50)], countDead: false)
        #expect(t.down.isEmpty)
    }

    @Test func backAfterTwoSuccesses() {
        var t = tracker(rounds: [.dead, .dead, .dead])
        #expect(t.update(["vpn": .alive(50)]).back.isEmpty)
        #expect(t.down == ["vpn"])
        #expect(t.update(["vpn": .alive(50)]).back == ["vpn"])
        #expect(t.down.isEmpty)
    }

    @Test func reportsNewlyDownOnce() {
        var t = tracker(rounds: [.dead, .dead])
        #expect(t.update(["vpn": .dead]).down == ["vpn"])
        #expect(t.update(["vpn": .dead]).down.isEmpty)
    }

    @Test func disconnectedExitIsForgotten() {
        var t = tracker(rounds: [.dead, .dead, .dead])
        t.update([:])
        #expect(t.down.isEmpty)
        #expect(!t.isSuspicious)
        // Подключился снова — считаем с нуля.
        t.update(["vpn": .dead])
        #expect(t.down.isEmpty)
    }

    @Test func suspiciousUntilRecovered() {
        var t = ExitHealthTracker()
        #expect(!t.isSuspicious)
        t.update(["vpn": .dead])
        #expect(t.isSuspicious)
        t.update(["vpn": .alive(50)])
        #expect(!t.isSuspicious)
    }

    @Test func wakeForgetsFailuresButNotDown() {
        var t = tracker(rounds: [.dead, .dead])
        t.forgetStreaks()
        t.update(["vpn": .dead])
        #expect(t.down.isEmpty)
        var dead = tracker(rounds: [.dead, .dead, .dead])
        dead.forgetStreaks()
        #expect(dead.down == ["vpn"])
    }
}
