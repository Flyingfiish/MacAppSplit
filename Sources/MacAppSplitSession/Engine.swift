import Foundation
import MacAppSplitCore

/// Only handles files inside this invocation's private directory, never in the app bundle.
final class Engine {
    private let directory: URL
    private let binary: URL
    private let config: URL
    private let candidate: URL
    private var worker: Process?
    private var previous: Configuration?

    init(directory: URL, image: Data) throws {
        guard image.count == SessionChannel.engineSize,
              SessionChannel.digest(image) == SessionChannel.engineDigest else { throw SessionFailure.integrity }
        self.directory = directory
        binary = directory.appendingPathComponent("sing-box")
        config = directory.appendingPathComponent("config.json")
        candidate = directory.appendingPathComponent("candidate.json")
        try image.write(to: binary, options: .withoutOverwriting)
        guard chmod(binary.path, 0o700) == 0 else { throw SessionFailure.unavailable }
    }

    private func launch(_ args: [String]) throws -> Process {
        let task = Process()
        task.executableURL = binary
        task.currentDirectoryURL = directory
        task.environment = ["HOME": directory.path, "TMPDIR": directory.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        task.arguments = args
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { throw SessionFailure.engine }
        return task
    }

    private func stop(_ task: Process) {
        if task.isRunning {
            task.terminate()
            for _ in 0..<40 {
                if !task.isRunning { break }
                Thread.sleep(forTimeInterval: 0.05)
            }
            if task.isRunning { _ = kill(task.processIdentifier, SIGKILL) }
        }
        task.waitUntilExit()
    }

    func close() {
        if let worker { stop(worker) }
        worker = nil
        _ = unlink(config.path)
        _ = unlink(candidate.path)
        _ = unlink(binary.path)
    }

    private func check(_ configuration: Configuration) throws {
        let serialized = try configuration.json.encoded(pretty: false)
        try serialized.write(to: candidate, options: .withoutOverwriting)
        defer { _ = unlink(candidate.path) }
        guard chmod(candidate.path, 0o600) == 0 else { throw SessionFailure.config }
        let validation = try launch(["check", "-c", candidate.path])
        for _ in 0..<80 {
            if !validation.isRunning { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard !validation.isRunning else {
            stop(validation)
            throw SessionFailure.config
        }
        validation.waitUntilExit()
        guard validation.terminationStatus == 0,
              rename(candidate.path, config.path) == 0 else { throw SessionFailure.config }
    }

    func apply(_ request: RoutingRequest, session: inout Session, network: NetworkState) throws -> SessionState {
        guard let change = try session.update(request, network: network, previous: previous,
                                             workerRunning: worker?.isRunning == true) else {
            guard let previous else { throw SessionFailure.engine }
            return previous.state
        }
        let next = change.configuration
        // Validate before touching the old worker. A rebuild drops stale sockets, cached
        // interface indices and routes but preserves the session grant and pinned exit.
        try check(next)
        if change.restart, let worker {
            stop(worker)
            self.worker = nil
        }
        if let worker {
            guard worker.isRunning, kill(worker.processIdentifier, SIGHUP) == 0 else { throw SessionFailure.engine }
        } else {
            worker = try launch(["run", "-c", config.path])
        }
        // Confirm that the new configuration created the expected TUN. No HTTP or DNS probes.
        for _ in 0..<100 {
            Thread.sleep(forTimeInterval: 0.05)
            guard worker?.isRunning == true else { throw SessionFailure.engine }
            if NetworkState.current().hasTunnel(address: session.address) {
                Thread.sleep(forTimeInterval: 0.12)
                if worker?.isRunning == true && NetworkState.current().hasTunnel(address: session.address) {
                    previous = next
                    return next.state
                }
            }
        }
        throw SessionFailure.engine
    }
}
