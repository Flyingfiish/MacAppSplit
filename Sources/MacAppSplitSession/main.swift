import Foundation
import LocalChannel
import MacAppSplitCore

private func serve(channel: SessionChannel, directory: URL, owner: uid_t) throws {
    let lock = mas_session_lock()
    guard lock >= 0 else {
        try channel.send(Greeting.failure(.busy))
        return
    }
    defer { mas_release_session_lock(lock) }
    try channel.send(Greeting.ready)
    let engine = try Engine(directory: directory, image: channel.receiveEngine())
    defer { engine.close() }
    var session: Session?
    while true {
        // EOF, invalid input and a missing heartbeat all end this privilege grant.
        let command = try channel.receive(Command.self, timeout: 20_000)
        switch command {
        case .apply(let request):
            let network = NetworkState.current()
            var current = try session ?? Session(start: request, network: network, uid: Int(owner))
            let state = try engine.apply(request, session: &current, network: network)
            session = current
            try channel.send(state)
        case .stop:
            engine.close()
            try channel.send(SessionState.stopped)
            return
        }
    }
}

private func run() throws {
    let args = CommandLine.arguments
    guard geteuid() == 0, args.count == 5, args[1] == "--session",
          args[0].range(of: #"^/private/var/run/MacAppSplit\.[a-zA-Z0-9]{8}/session$"#,
                        options: .regularExpression) != nil,
          args[2].range(of: #"^/tmp/macappsplit\.[a-zA-Z0-9]{6}/control$"#,
                        options: .regularExpression) != nil,
          let uid = uid_t(args[3]), uid > 0, let pid = pid_t(args[4]), pid > 1
    else { throw SessionFailure.invalidRequest }
    let directory = URL(fileURLWithPath: args[0]).deletingLastPathComponent()
    var attributes = stat()
    guard lstat(directory.path, &attributes) == 0,
          attributes.st_uid == 0, attributes.st_mode & S_IFMT == S_IFDIR,
          attributes.st_mode & 0o777 == 0o700 else { throw SessionFailure.unavailable }
    _ = umask(0o077)
    _ = unlink(args[0])
    defer {
        for name in ["sing-box", "config.json", "candidate.json"] {
            _ = unlink(directory.appendingPathComponent(name).path)
        }
        _ = rmdir(directory.path)
    }
    let channel = try SessionChannel(path: args[2], owner: uid, pid: pid)
    try channel.endOnTerminationSignal()
    do {
        try serve(channel: channel, directory: directory, owner: uid)
    } catch let reason as SessionFailure {
        try? channel.send(SessionState.failed(reason))
    } catch {
        try? channel.send(SessionState.failed(.interrupted))
    }
}

do { try run() } catch { exit(1) }
