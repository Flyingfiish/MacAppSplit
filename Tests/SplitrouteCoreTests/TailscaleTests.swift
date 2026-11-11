import Foundation
import Testing
@testable import SplitrouteCore

/// Разбор `tailscale status --json`: выбран ли exit node и какой.
struct TailscaleTests {
    func reading(_ json: String) -> TailscaleStatus.Reading {
        TailscaleStatus.reading(fromStatusJSON: Data(json.utf8))
    }

    @Test func activeExitNode() {
        let json = #"""
        {"ExitNodeStatus":{"ID":"nX1","Online":true,"TailscaleIPs":["100.71.44.26/32"]},
         "Peer":{"k1":{"ID":"nA","HostName":"laptop","ExitNode":false,"Online":true},
                 "k2":{"ID":"nX1","HostName":"test-parking","DNSName":"test-parking.tailae6d29.ts.net.","ExitNode":true,"Online":true}}}
        """#
        #expect(reading(json) == .exitNode(.init(hostName: "test-parking", online: true)))
    }

    @Test func noExitNode() {
        #expect(reading(#"{"Peer":{"k1":{"ID":"nA","HostName":"laptop","ExitNode":false}}}"#) == .noExitNode)
    }

    @Test func offlineExitNodeUsesDNSNameWhenNoHostName() {
        let json = #"{"ExitNodeStatus":{"ID":"nX1","Online":false},"Peer":{"k":{"ID":"nX1","DNSName":"vps-tokyo.tail.ts.net.","Online":false}}}"#
        #expect(reading(json) == .exitNode(.init(hostName: "vps-tokyo", online: false)))
    }

    /// Непонятный ответ — не то же самое, что «exit node не выбран».
    @Test func brokenJSON() {
        #expect(reading("not json") == .failed)
    }
}
