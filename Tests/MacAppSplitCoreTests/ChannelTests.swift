import Foundation
import XCTest
@testable import MacAppSplitCore

final class ChannelTests: XCTestCase {
    func testAuthenticatedSingleUseConnection() throws {
        let endpoint = try SessionListener()
        let path = endpoint.path
        let client = try SessionChannel(path: path, owner: getuid(), pid: getpid())
        let server = try endpoint.accept(owner: getuid())
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertThrowsError(try SessionChannel(path: path, owner: getuid(), pid: getpid()))
        XCTAssertThrowsError(try endpoint.accept(owner: getuid(), timeout: 1))
        let request = Command.apply(RoutingRequest(identity: nil, applications: ["/Applications/Тест.app"]))
        try client.send(request)
        XCTAssertEqual(try server.receive(Command.self), request)
        try server.send(SessionState.active(tunnel: "utun4", physical: "en1"))
        XCTAssertEqual(try client.receive(SessionState.self), .active(tunnel: "utun4", physical: "en1"))
        try client.send(Command.stop)
        XCTAssertEqual(try server.receive(Command.self), .stop)
    }

    func testWrongIdentityIsRefused() throws {
        let endpoint = try SessionListener()
        XCTAssertThrowsError(try SessionChannel(path: endpoint.path, owner: getuid(), pid: getpid() + 1))
        XCTAssertThrowsError(try endpoint.accept(owner: getuid() + 1, timeout: 200))
        let second = try SessionListener()
        XCTAssertThrowsError(try SessionChannel(path: second.path, owner: getuid() + 1, pid: getpid()))
    }

    func testBoundedFramesAndTimeouts() throws {
        let endpoint = try SessionListener()
        let client = try SessionChannel(path: endpoint.path, owner: getuid(), pid: getpid())
        let server = try endpoint.accept(owner: getuid())
        XCTAssertThrowsError(try client.send(String(repeating: "x", count: 131_073)))
        XCTAssertThrowsError(try server.receive(Command.self, timeout: 20))
        try client.send("not a command")
        XCTAssertThrowsError(try server.receive(Command.self))
    }

    func testClosedPeerInvalidatesControl() throws {
        let endpoint = try SessionListener()
        let client = try SessionChannel(path: endpoint.path, owner: getuid(), pid: getpid())
        do {
            let server = try endpoint.accept(owner: getuid())
            try server.send(SessionState.stopped)
            XCTAssertEqual(try client.receive(SessionState.self), .stopped)
        }
        XCTAssertThrowsError(try client.receive(SessionState.self, timeout: 100))
        XCTAssertThrowsError(try client.send(Command.stop, timeout: 100))
    }
}
