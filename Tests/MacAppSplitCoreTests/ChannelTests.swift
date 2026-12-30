import Foundation
import XCTest
@testable import MacAppSplitCore

final class ChannelTests: XCTestCase {
    // The client must wait for the listener to act on the accepted socket before checking its PID.
    private func startClient(path: String, _ body: @escaping @Sendable (String) throws -> Void) -> DispatchGroup {
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) {
            do { try body(path) }
            catch { XCTFail("Client failed: \(error)") }
        }
        return group
    }

    func testAuthenticatedSingleUseConnection() throws {
        let endpoint = try SessionListener()
        let request = Command.apply(RoutingRequest(identity: nil, applications: ["/Applications/Тест.app"],
                                                   rebuildTunnel: true))
        let client = startClient(path: endpoint.path) { path in
            let channel = try SessionChannel(path: path, owner: getuid(), pid: getpid())
            try channel.send(request)
            XCTAssertEqual(try channel.receive(SessionState.self), .active(tunnel: "utun4", physical: "en1"))
            try channel.send(Command.stop)
        }
        let server = try endpoint.accept(owner: getuid())
        XCTAssertFalse(FileManager.default.fileExists(atPath: endpoint.path))
        XCTAssertThrowsError(try SessionChannel(path: endpoint.path, owner: getuid(), pid: getpid()))
        XCTAssertThrowsError(try endpoint.accept(owner: getuid(), timeout: 1))
        XCTAssertEqual(try server.receive(Command.self), request)
        try server.send(SessionState.active(tunnel: "utun4", physical: "en1"))
        XCTAssertEqual(try server.receive(Command.self), .stop)
        XCTAssertEqual(client.wait(timeout: .now() + 3), .success)
    }

    func testWrongIdentityIsRefused() throws {
        let endpoint = try SessionListener()
        let wrongPID = startClient(path: endpoint.path) { path in
            XCTAssertThrowsError(try SessionChannel(path: path, owner: getuid(), pid: getpid() + 1))
        }
        let server = try endpoint.accept(owner: getuid())
        XCTAssertEqual(wrongPID.wait(timeout: .now() + 3), .success)
        XCTAssertThrowsError(try server.receive(Command.self, timeout: 100))
        let second = try SessionListener()
        let wrongOwner = startClient(path: second.path) { path in
            XCTAssertThrowsError(try SessionChannel(path: path, owner: getuid(), pid: getpid()))
        }
        XCTAssertThrowsError(try second.accept(owner: getuid() + 1, timeout: 2_000))
        XCTAssertEqual(wrongOwner.wait(timeout: .now() + 3), .success)
        let third = try SessionListener()
        XCTAssertThrowsError(try SessionChannel(path: third.path, owner: getuid() + 1, pid: getpid()))
    }

    func testBoundedFramesAndTimeouts() throws {
        let endpoint = try SessionListener()
        let client = startClient(path: endpoint.path) { path in
            let channel = try SessionChannel(path: path, owner: getuid(), pid: getpid())
            XCTAssertThrowsError(try channel.send(String(repeating: "x", count: 131_073)))
            XCTAssertEqual(try channel.receive(Greeting.self), .ready)
            try channel.send("not a command")
        }
        let server = try endpoint.accept(owner: getuid())
        XCTAssertThrowsError(try server.receive(Command.self, timeout: 20))
        try server.send(Greeting.ready)
        XCTAssertThrowsError(try server.receive(Command.self))
        XCTAssertEqual(client.wait(timeout: .now() + 3), .success)
    }

    func testClosedPeerInvalidatesControl() throws {
        let endpoint = try SessionListener()
        let client = startClient(path: endpoint.path) { path in
            let channel = try SessionChannel(path: path, owner: getuid(), pid: getpid())
            try channel.send(Greeting.ready)
            XCTAssertEqual(try channel.receive(SessionState.self), .stopped)
            XCTAssertThrowsError(try channel.receive(SessionState.self, timeout: 500))
            XCTAssertThrowsError(try channel.send(Command.stop, timeout: 500))
        }
        do {
            let server = try endpoint.accept(owner: getuid())
            // Test a disconnect after mutual authentication. Darwin stops exposing the peer's
            // PID as soon as its endpoint closes, even if unread data is still buffered.
            XCTAssertEqual(try server.receive(Greeting.self), .ready)
            try server.send(SessionState.stopped)
        }
        XCTAssertEqual(client.wait(timeout: .now() + 3), .success)
    }

    func testPeerLostDuringHandshakeCannotDeliverCommands() throws {
        let endpoint = try SessionListener()
        let client = startClient(path: endpoint.path) { path in
            XCTAssertThrowsError(try SessionChannel(path: path, owner: getuid(), pid: getpid())
                .receive(Command.self, timeout: 1_000))
        }
        _ = try endpoint.accept(owner: getuid())
        XCTAssertEqual(client.wait(timeout: .now() + 3), .success)
    }
}
