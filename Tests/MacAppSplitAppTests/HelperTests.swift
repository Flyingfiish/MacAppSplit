#if DEBUG
import Foundation
import XCTest
import MacAppSplitCore
@testable import MacAppSplit

/// Restricted to an ephemeral GitHub-hosted macOS runner. No TUN, routing change, CLI or Apple event.
/// Only the grant is substituted. Run the same bootstrap, helper, channel, digest check and shutdown.
final class HelperTests: XCTestCase {
    func testDisposableSession() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted",
              env["MACAPPSPLIT_SMOKE_SESSION"] == "1",
              let path = env["MACAPPSPLIT_HOST_HELPER"], let engine = env["MACAPPSPLIT_ARM_ENGINE"] else {
            throw XCTSkip("Runs only on disposable macOS CI hosts")
        }
        let helper = try Data(contentsOf: URL(fileURLWithPath: path))
        let digest = SessionChannel.digest(helper)
        let bytes = try Data(contentsOf: URL(fileURLWithPath: engine))
        XCTAssertEqual(SessionChannel.digest(bytes), SessionChannel.engineDigest)
        let rootDir = "/private/var/run"
        func sessionFiles() throws -> Set<String> {
            Set(try FileManager.default.contentsOfDirectory(atPath: rootDir).filter {
                $0.hasPrefix("MacAppSplit.") || $0 == "io.github.flyingfiish.MacAppSplit.lock"
            })
        }
        let initialFiles = try sessionFiles()
        func start() throws -> SessionChannel {
            let listener = try SessionListener()
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
            task.arguments = ["-n", "/bin/sh", "-eu", "-c", Authorization.bootstrap, "MacAppSplit",
                              path, digest, listener.path, String(getuid()), String(getpid())]
            task.standardInput = FileHandle.nullDevice
            try task.run()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { throw SessionFailure.authorization }
            return try listener.accept(owner: 0)
        }

        func expectCleanup() throws {
            for _ in 0..<100 {
                if try sessionFiles() == initialFiles { return }
                Thread.sleep(forTimeInterval: 0.05)
            }
            XCTAssertEqual(try sessionFiles(), initialFiles)
        }

        do {
            print("Testing the authorized session, exclusive lock and explicit stop")
            let channel = try start()
            XCTAssertEqual(try channel.receive(Greeting.self), .ready)
            let duplicate = try start()
            XCTAssertEqual(try duplicate.receive(Greeting.self), .failure(.busy))
            try channel.sendEngine(bytes)
            try channel.send(Command.stop)
            XCTAssertEqual(try channel.receive(SessionState.self), .stopped)
        }
        try expectCleanup()
        do {
            print("Testing rejection of altered engine bytes")
            let channel = try start()
            XCTAssertEqual(try channel.receive(Greeting.self), .ready)
            var corrupt = bytes
            corrupt[0] ^= 1
            try channel.sendEngine(corrupt)
            XCTAssertEqual(try channel.receive(SessionState.self), .failed(.integrity))
        }
        try expectCleanup()
        do {
            print("Testing rejection without a verified Tailscale exit")
            let channel = try start()
            XCTAssertEqual(try channel.receive(Greeting.self), .ready)
            try channel.sendEngine(bytes)
            try channel.send(Command.apply(.init(identity: nil, applications: [])))
            XCTAssertEqual(try channel.receive(SessionState.self), .failed(.noTunnel))
        }
        try expectCleanup()
        do {
            print("Testing cleanup after disconnection")
            let channel = try start()
            XCTAssertEqual(try channel.receive(Greeting.self), .ready)
            try channel.sendEngine(bytes)
            // GUI exits before sending anything else.
        }
        try expectCleanup()
    }
}
#endif
