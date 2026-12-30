/// One pending rebuild per wake. Heartbeats continue during the short settling period
/// so a missing exit is still blocked immediately. No delayed work survives a stop.
package struct WakeRecovery: Sendable {
    package struct Sample: Sendable {
        var continuous = ContinuousClock.now
        var awake = SuspendingClock.now

        package init() {}
    }

    private var last: Sample
    private var lastWake: SuspendingClock.Instant?
    private var deadline: SuspendingClock.Instant?

    package init(at now: Sample = Sample()) {
        last = now
    }

    package var pending: Bool { deadline != nil }

    private mutating func observe(_ now: Sample, notification: Bool) {
        // A sleep advances only the continuous clock. A slow local CLI call, a clock
        // adjustment or a busy main thread must not cause a gratuitous restart.
        let slept = (now.continuous - last.continuous) - (now.awake - last.awake)
        last = now
        let duplicate = lastWake.map { now.awake - $0 < .seconds(6) } ?? false
        guard slept >= .seconds(1) || (notification && !duplicate) else { return }
        lastWake = now.awake
        deadline = now.awake.advanced(by: .seconds(2))
    }

    package mutating func didWake(at now: Sample = Sample()) {
        observe(now, notification: true)
    }

    package mutating func requestNow() {
        deadline = last.awake
    }

    /// Called only when the GUI is ready to send the next serialized request.
    package mutating func takeRebuild(at now: Sample = Sample()) -> Bool {
        observe(now, notification: false)
        guard let deadline, now.awake >= deadline else { return false }
        self.deadline = nil
        return true
    }
}
