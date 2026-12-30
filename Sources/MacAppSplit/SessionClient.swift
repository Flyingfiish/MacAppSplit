import Foundation
import MacAppSplitCore
import MacAppSplitDesktop

/// The macOS authentication dialog owns the password. There is no installer, privilege cache,
/// login item, launch daemon or credential in this app.
enum Authorization {
    // All inputs are argv values. AppleScript quotes them individually, including the fixed bootstrap.
    static let appleScript = """
    on run argv
        set shellCommand to "/bin/sh -eu -c"
        repeat with valueArg in argv
            set shellCommand to shellCommand & " " & quoted form of (contents of valueArg)
        end repeat
        do shell script shellCommand with administrator privileges
    end run
    """

    // Copy first, verify the private copy and only then execute it. No user-controlled file is
    // sourced by the shell. The helper unlinks its own executable after startup.
    static let bootstrap = #"""
    umask 077
    cd /private/var/run
    work=$(/usr/bin/mktemp -d /private/var/run/MacAppSplit.XXXXXXXX)
    trap '/bin/rm -f "$work/session"; /bin/rmdir "$work" 2>/dev/null || true' EXIT
    /bin/dd if="$1" of="$work/session" bs=1048576 count=16 2>/dev/null
    actual=$(/usr/bin/env -i PATH=/usr/bin:/bin /usr/bin/shasum -a 256 "$work/session" | /usr/bin/cut -d ' ' -f 1)
    test "$actual" = "$2"
    /bin/chmod 700 "$work/session"
    "$work/session" --session "$3" "$4" "$5" </dev/null >/dev/null 2>&1 &
    trap - EXIT
    """#

    private static func run(_ path: String, _ arguments: [String]) throws -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        return task.terminationStatus == 0
    }

    static func connect() throws -> SessionChannel {
        let bundle = Bundle.main
        guard geteuid() != 0, bundle.bundleURL.path == "/Applications/MacAppSplit.app",
              let digest = bundle.object(forInfoDictionaryKey: "MacAppSplitHelperSHA256") as? String,
              digest.count == 64, digest.allSatisfy(\.isHexDigit),
              let imageURL = bundle.url(forResource: "sing-box", withExtension: nil) else {
            throw SessionFailure.unsupported
        }
        let helper = bundle.bundleURL.appendingPathComponent("Contents/MacOS/macappsplit-session")
        guard try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", bundle.bundlePath]),
              let file = try? Data(contentsOf: helper), SessionChannel.digest(file) == digest,
              let engine = try? Data(contentsOf: imageURL),
              engine.count == SessionChannel.engineSize,
              SessionChannel.digest(engine) == SessionChannel.engineDigest else {
            throw SessionFailure.integrity
        }
        let listener = try SessionListener()
        let args = ["-e", appleScript, bootstrap, "MacAppSplit", helper.path, digest,
                    listener.path, String(getuid()), String(getpid())]
        guard try run("/usr/bin/osascript", args) else { throw SessionFailure.authorization }
        let channel = try listener.accept(owner: 0)
        switch try channel.receive(Greeting.self, timeout: 5_000) {
        case .failure(let failure): throw failure
        case .ready: break
        }
        try channel.sendEngine(engine)
        return channel
    }
}

struct Reading: Sendable {
    let status: TailscaleStatus
    let network: NetworkState

    static func local(previous: TailscaleStatus? = nil) -> Self {
        Self(status: .read(previous: previous), network: .current())
    }

    var ready: Bool {
        network.physical != nil && network.tunnel(for: status.identity) != nil
    }
}

struct Refresh: Sendable {
    let reading: Reading
    let state: SessionState
}

protocol SessionServicing: Actor {
    func refresh(apps: [String], activating identity: ExitIdentity?, rebuildTunnel: Bool) -> Refresh
    func stop() -> SessionState
}

/// Serial ownership keeps CLI, socket I/O, engine validation and authorization off the UI thread.
actor SessionClient: SessionServicing {
    private var channel: SessionChannel?
    private var original: TailscaleStatus?

    func refresh(apps: [String], activating identity: ExitIdentity?, rebuildTunnel: Bool) -> Refresh {
        if let identity {
            do {
                guard channel == nil else { throw SessionFailure.busy }
                channel = try Authorization.connect()
            } catch {
                return .init(reading: .local(), state: .failed((error as? SessionFailure) ?? .unavailable))
            }
            // An authorization prompt can stay open across a network or exit-node switch.
            let now = Reading.local()
            guard now.ready, now.status.identity == identity else {
                _ = stop()
                return .init(reading: now, state: .failed(.noTunnel))
            }
            original = now.status
            return sync(reading: now, apps: apps)
        }
        return sync(reading: .local(previous: original), apps: apps, rebuildTunnel: rebuildTunnel)
    }

    private func sync(reading: Reading, apps: [String], rebuildTunnel: Bool = false) -> Refresh {
        guard let connection = channel else { return .init(reading: reading, state: .stopped) }
        do {
            let request = RoutingRequest(identity: reading.status.identity, applications: apps,
                                         rebuildTunnel: rebuildTunnel)
            try connection.send(Command.apply(request))
            let state = try connection.receive(SessionState.self)
            if case .failed = state { channel = nil; original = nil }
            return .init(reading: reading, state: state)
        } catch {
            channel = nil
            original = nil
            return .init(reading: reading, state: .failed(.interrupted))
        }
    }

    func stop() -> SessionState {
        guard let connection = channel else { return .stopped }
        defer { channel = nil; original = nil }
        do {
            try connection.send(Command.stop)
            return try connection.receive(SessionState.self, timeout: 5_000)
        } catch { return .failed(.interrupted) }
    }
}
