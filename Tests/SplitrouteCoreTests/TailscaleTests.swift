import Foundation
import Testing
@testable import SplitrouteCore

/// Разбор `tailscale status --json`: выбран ли exit node и какой.
struct TailscaleTests {
    func node(_ json: String) -> TailscaleStatus.ExitNode? {
        TailscaleStatus.exitNode(fromStatusJSON: Data(json.utf8))
    }

    @Test func activeExitNode() {
        let json = #"""
        {"ExitNodeStatus":{"ID":"nX1","Online":true,"TailscaleIPs":["100.71.44.26/32"]},
         "Peer":{"k1":{"ID":"nA","HostName":"laptop","ExitNode":false,"Online":true},
                 "k2":{"ID":"nX1","HostName":"test-parking","DNSName":"test-parking.tailae6d29.ts.net.","ExitNode":true,"Online":true}}}
        """#
        #expect(node(json) == .init(hostName: "test-parking", online: true))
    }

    @Test func noExitNode() {
        #expect(node(#"{"Peer":{"k1":{"ID":"nA","HostName":"laptop","ExitNode":false}}}"#) == nil)
    }

    @Test func offlineExitNodeUsesDNSNameWhenNoHostName() {
        let json = #"{"ExitNodeStatus":{"ID":"nX1","Online":false},"Peer":{"k":{"ID":"nX1","DNSName":"vps-tokyo.tail.ts.net.","Online":false}}}"#
        #expect(node(json) == .init(hostName: "vps-tokyo", online: false))
    }

    @Test func brokenJSON() {
        #expect(node("not json") == nil)
    }
}
