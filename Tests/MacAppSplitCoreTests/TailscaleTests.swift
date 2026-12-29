import Foundation
import XCTest
import MacAppSplitCore
@testable import MacAppSplitDesktop

final class TailscaleTests: XCTestCase {
    private let fixture = """
        {"BackendState":"Running","Self":{"ID":"local1","TailscaleIPs":["100.66.11.73","fd7a:115c:a1e0::3"]},
         "ExitNodeStatus":{"ID":"exit1","Online":true},
         "Peer":{"key2":{"ID":"exit2","HostName":"other","ExitNode":true},
                 "key1":{"ID":"exit1","HostName":"home-gw","Online":true}}}
        """

    private func reading(_ from: String = "", _ to: String = "") -> TailscaleStatus {
        .parse(Data(fixture.replacingOccurrences(of: from, with: to).utf8))
    }

    func testPeerMatchedByStableID() {
        let local = ExitIdentity(localID: "local1", exitID: "exit1", address: "100.66.11.73")
        XCTAssertEqual(reading(), .connected(local, "home-gw"))
        XCTAssertEqual(reading("home-gw", "home\\n-gw"), .connected(local, "home-gw"))
        XCTAssertEqual(reading("Peer", "Missing"), .connected(local, "Exit Node"))
    }

    func testErrorsAreNotAnExit() {
        XCTAssertEqual(TailscaleStatus.parse(Data("warning: not JSON".utf8)), .unavailable)
        XCTAssertEqual(reading("Running", "Stopped"), .disconnected)
        XCTAssertEqual(reading("ExitNodeStatus", "Ignored"), .noExit)
        XCTAssertEqual(reading(#""exit1","Online":true"#, #""exit1","Online":false"#), .offline)
        XCTAssertNil(reading("exit1", "").identity)
        XCTAssertNil(reading("exit1", "local1").identity)
        XCTAssertNil(reading("local1", "bad id").identity)
    }

    func testHeartbeatReusesOnlyLabelAndNeverStaleConnectivity() {
        let previous = reading()
        let compact = reading("Peer", "Ignored")
        XCTAssertEqual(compact.reusingName(from: previous), previous)
        let other = reading("exit1", "exit3")
        XCTAssertEqual(other.reusingName(from: previous), other)
        for value in [TailscaleStatus.unavailable, .offline, .noExit, .disconnected] {
            XCTAssertEqual(value.reusingName(from: previous), value)
        }
    }

    func testStrictAddressSelection() {
        for value in ["100.64.0.1", "100.127.255.254"] {
            XCTAssertEqual(reading("100.66.11.73", value).identity?.address, value)
        }
        for value in ["100.63.255.255", "100.128.0.0", "100.255.333.1", "100.64.1.",
                      "100.64.0.01", "100.64.+1.2", "10.0.0.1", "127.0.0.1", "100.100.10.2/32"] {
            XCTAssertEqual(reading("100.66.11.73", value), .unsupportedAddress, value)
        }
        XCTAssertEqual(reading("fd7a:115c:a1e0::3", "100.64.0.15"), .unsupportedAddress)
    }

    func testStatusWithoutPeerListAndTopLevelLocalIP() {
        let raw = """
        {"BackendState":"Running","Self":{"ID":"1"},"TailscaleIPs":["100.64.10.20"],
         "ExitNodeStatus":{"ID":"2","Online":true}}
        """
        XCTAssertEqual(TailscaleStatus.parse(Data(raw.utf8)).identity?.address, "100.64.10.20")
    }
}
