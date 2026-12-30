import Foundation
import XCTest
@testable import MacAppSplitCore

private let identity = ExitIdentity(localID: "123", exitID: "198", address: "100.72.0.5")
private let application = "/Applications/Browse (Test)+.app"
private let start = RoutingRequest(identity: identity, applications: [application])
private let local = InterfaceAddress("en0", "192.168.11.34", prefix: 24)
private let tail = InterfaceAddress("utun21", identity.address)
private let active = NetworkState(addresses: [local, tail], routedInterfaces: ["utun21", "en0"])
private let none = NetworkState(addresses: [], routedInterfaces: [])

extension JSONValue {
    var values: [Self] {
        if case .array(let array) = self { return array }
        return []
    }
}

final class ConfigTests: XCTestCase {
    private func session() throws -> Session {
        try Session(start: start, network: active, uid: 501)
    }

    func testExactEscapedPrefix() throws {
        let pattern = try XCTUnwrap(Exceptions.pattern(for: application))
        XCTAssertEqual(pattern, #"^/Applications/Browse \(Test\)\+\.app/"#)
        let regex = try NSRegularExpression(pattern: pattern)
        func matches(_ s: String) -> Bool {
            regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
        }
        XCTAssertTrue(matches(application + "/Contents/MacOS/Browser"))
        XCTAssertTrue(matches(application + "/Contents/Helpers/Renderer.app/Contents/MacOS/Renderer"))
        XCTAssertFalse(matches(application + ".old/Contents/MacOS/Browser"))
        XCTAssertFalse(matches("/tmp" + application + "/Contents/MacOS/Browser"))
        XCTAssertFalse(matches("/Applications/Browse Test.app/Contents/MacOS/Browser"))
        XCTAssertEqual(Exceptions.pattern(for: "/Applications/$\u{0301}.app"), "^/Applications/\\$\u{0301}\\.app/")
    }

    func testOnlyAppBundlesArePermitted() throws {
        let session = try session()
        for bad in ["", "/", "/tmp/App.app", "Relative.app", "/Applications/", "/Applications/.app",
                    "/Applications//Foo.app", "/Applications/../Foo.app", "/Applications/X.app/PlugIns/Y.app",
                    "/Applications/Tailscale.app", "/Applications/MacAppSplit.app",
                    "/Applications/Foo\n.app", "/Users/test/Documents/Game.app", "/Applications/*.exe"] {
            XCTAssertNil(Exceptions.pattern(for: bad), bad)
            XCTAssertThrowsError(try session.evaluate(.init(identity: identity, applications: [bad]), network: active))
        }
        XCTAssertTrue(Exceptions.accepts("/Users/alice/Applications/Игры/Океан.app"))
        XCTAssertTrue(Exceptions.accepts("/System/Applications/Utilities/Terminal.app"))
        let tooMany = Array(repeating: application, count: Exceptions.limit + 1)
        XCTAssertThrowsError(try session.evaluate(.init(identity: identity, applications: tooMany), network: active))
    }

    func testUniqueRealInterfacesRequired() {
        for name in ["lo0", "en1", "vpn", "utun", "utun4%en0", "utun４", "utun;bad"] {
            let network = NetworkState(addresses: [.init(name, identity.address), local], routedInterfaces: ["en0"])
            XCTAssertNil(network.tunnel(for: identity))
            XCTAssertThrowsError(try Session(start: start, network: network, uid: 501))
        }
        let ambiguous = NetworkState(addresses: [local, tail, .init("utun3", tail.address)], routedInterfaces: ["en0"])
        XCTAssertNil(ambiguous.tunnel(for: identity))
        XCTAssertThrowsError(try Session(start: start, network: active, uid: 0))
        XCTAssertThrowsError(try Session(start: start, network: none, uid: 501))
        for name in ["en", "en0\n", "en1;do", "bridge0", "ap1", "enX", "utun10"] {
            let network = NetworkState(addresses: [.init(name, local.address)], routedInterfaces: [name])
            XCTAssertNil(network.physical)
        }
    }

    func testFreeSubnetCannotOverlapExistingVPN() {
        let first = InterfaceAddress("utun18", "198.18.250.1", prefix: 15)
        let second = InterfaceAddress("en7", "203.0.113.2", prefix: 32)
        let third = InterfaceAddress("utun9", "192.0.2.1", prefix: 30)
        XCTAssertEqual(NetworkState(addresses: [first], routedInterfaces: []).freeAddress, "203.0.113.1")
        XCTAssertNil(NetworkState(addresses: [first, second, third], routedInterfaces: []).freeAddress)
        let ipv6 = InterfaceAddress("utun2", "fdb8:40ae:546c:c612::1", prefix: 64)
        XCTAssertEqual(NetworkState(addresses: [ipv6], routedInterfaces: []).freeAddress, "198.19.254.1")
    }

    func testNoControlServersResolversOrUnboundOutbounds() throws {
        let config = try session().evaluate(start, network: active)
        XCTAssertEqual(config.state, .active(tunnel: "utun21", physical: "en0"))
        let json = config.json
        XCTAssertNil(json["experimental"])
        XCTAssertNil(json["endpoints"])
        XCTAssertNil(json["dns"])
        XCTAssertEqual(json["log"], ["disabled": true])
        let inbound = try XCTUnwrap(json["inbounds"]?.values.first)
        XCTAssertEqual(json["inbounds"]?.values.count, 1)
        XCTAssertEqual(inbound["type"], "tun")
        XCTAssertEqual(inbound["dns_mode"], "disabled")
        XCTAssertTrue(inbound["route_exclude_address"]!.values.contains("100.64.0.0/10"))
        XCTAssertEqual(json["route"]?["final"], "exit")
        let outputs = try XCTUnwrap(json["outbounds"]?.values)
        XCTAssertEqual(outputs, [
            ["type": "direct", "tag": "physical", "bind_interface": "en0"],
            ["type": "direct", "tag": "exit", "bind_interface": "utun21"]
        ])
        let rules = try XCTUnwrap(json["route"]?["rules"]?.values)
        let appRule = try XCTUnwrap(rules.first { $0["user_id"] != nil && $0["action"] == "route" })
        XCTAssertEqual(appRule["user_id"], [501])
        XCTAssertEqual(appRule["process_path_regex"], [#"^/Applications/Browse \(Test\)\+\.app/"#])
        XCTAssertEqual(appRule["outbound"], "physical")
        XCTAssertEqual(rules.last, ["ip_version": 6, "action": "reject"])
        let data = String(decoding: try json.encoded(), as: UTF8.self)
        XCTAssertFalse(data.contains("://"))
        XCTAssertFalse(data.contains(identity.address))
    }

    func testBlockedOnLossOrSwitchAndAutomaticRecovery() throws {
        let session = try session()
        let switched = ExitIdentity(localID: identity.localID, exitID: "other", address: identity.address)
        let newDevice = ExitIdentity(localID: "other", exitID: identity.exitID, address: identity.address)
        for (id, net) in [(nil as ExitIdentity?, active), (identity, none), (switched, active), (newDevice, active),
                          (identity, NetworkState(addresses: [tail], routedInterfaces: []))] {
            let config = try session.evaluate(.init(identity: id, applications: [application]), network: net)
            XCTAssertEqual(config.state, .blocked)
            XCTAssertEqual(config.json["route"]?["rules"]?.values.last, ["inbound": ["tun-in"], "action": "reject"])
            XCTAssertNil(config.json["route"]?["final"])
            XCTAssertFalse(String(decoding: try config.json.encoded(), as: UTF8.self).contains("Browse"))
        }
        let restored = NetworkState(addresses: [local, .init("utun6", tail.address)], routedInterfaces: ["en0"])
        let result = try session.evaluate(start, network: restored)
        XCTAssertEqual(result.state, .active(tunnel: "utun6", physical: "en0"))
    }

    func testStableConfigForUnchangedSelection() throws {
        let session = try session()
        let duplicate = RoutingRequest(identity: identity, applications: [application, application])
        XCTAssertEqual(try session.evaluate(start, network: active), try session.evaluate(duplicate, network: active))
    }

    func testHeartbeatsKeepConnectionsAndPolicyChangesRequireNewTunnel() throws {
        var session = try session()
        let current = try XCTUnwrap(session.update(start, network: active, previous: nil)).configuration
        let initialIP = session.address
        let first = InterfaceAddress("utun33", initialIP, prefix: 30)
        let running = NetworkState(addresses: [first, local, tail], routedInterfaces: ["utun33", "en0"])
        XCTAssertNil(try session.update(start, network: running, previous: current))
        XCTAssertEqual(session.address, initialIP)
        let paused = RoutingRequest(identity: nil, applications: [application])
        let blocked = try XCTUnwrap(session.update(paused, network: running, previous: current)).configuration
        XCTAssertEqual(blocked.state, .blocked)
        XCTAssertNotEqual(initialIP, session.address)
        let second = InterfaceAddress("utun34", session.address, prefix: 30)
        let restored = NetworkState(addresses: [second, local, tail], routedInterfaces: ["en0"])
        XCTAssertNil(try session.update(paused, network: restored, previous: blocked))
        let resumed = try XCTUnwrap(session.update(start, network: restored, previous: blocked)).configuration
        XCTAssertEqual(resumed, current)
        XCTAssertEqual(session.address, initialIP)
    }

    func testPhysicalHandoverUpdatesTheBoundRoute() throws {
        var session = try session()
        let initial = try XCTUnwrap(session.update(start, network: active, previous: nil)).configuration
        let alt = InterfaceAddress("en7", "172.20.1.23", prefix: 24)
        let network = NetworkState(addresses: [local, alt, tail], routedInterfaces: ["en7", "en0"])
        let updated = try XCTUnwrap(session.update(start, network: network, previous: initial)).configuration
        XCTAssertEqual(updated.state, .active(tunnel: "utun21", physical: "en7"))
        let routes = try XCTUnwrap(updated.json["outbounds"]?.values)
        XCTAssertEqual(routes.first?["bind_interface"], "en7")
        XCTAssertEqual(routes.last?["bind_interface"], "utun21")
    }

    private func live(_ session: Session, wifi: InterfaceAddress = local,
                      vpn: InterfaceAddress = tail) -> NetworkState {
        NetworkState(addresses: [wifi, vpn, .init("utun33", session.address, prefix: 30)],
                     routedInterfaces: ["en0"])
    }

    func testWakeRebuildsUnchangedTunnelExactlyOnce() throws {
        var session = try session()
        let initial = try session.evaluate(start, network: active)
        let address = session.address
        let wake = RoutingRequest(identity: identity, applications: [application], rebuildTunnel: true)
        let before = live(session)
        let change = try XCTUnwrap(session.update(wake, network: before, previous: initial))
        XCTAssertTrue(change.restart)
        XCTAssertNotEqual(address, session.address)
        XCTAssertEqual(change.configuration.state, initial.state)
        XCTAssertEqual(change.configuration.json["route"], initial.json["route"])
        XCTAssertEqual(change.configuration.json["outbounds"], initial.json["outbounds"])
        let after = live(session)
        XCTAssertNil(try session.update(start, network: after, previous: change.configuration))
        let edit = RoutingRequest(identity: identity, applications: [])
        let selection = try XCTUnwrap(session.update(edit, network: after, previous: change.configuration))
        XCTAssertFalse(selection.restart)
    }

    func testLostWorkerTunnelAndReusedInterfaceNamesAreRebuilt() throws {
        for scenario in 0..<4 {
            var session = try session()
            let previous = try session.evaluate(start, network: active)
            let address = session.address
            let network: NetworkState
            switch scenario {
            case 0: network = live(session) // worker exited, address still visible
            case 1: network = active // worker alive, TUN disappeared
            case 2: network = live(session, wifi: .init("en0", "192.168.11.99", prefix: 24))
            default: network = live(session, vpn: .init("utun21", identity.address, index: 55))
            }
            let change = try XCTUnwrap(session.update(start, network: network, previous: previous,
                                                     workerRunning: scenario != 0))
            XCTAssertTrue(change.restart)
            XCTAssertNotEqual(session.address, address)
            XCTAssertEqual(change.configuration.state, previous.state)
            XCTAssertEqual(change.configuration.json["outbounds"], previous.json["outbounds"])
        }
    }

    func testWakeDoesNotReauthorizeADifferentExitOrDevice() throws {
        let other = ExitIdentity(localID: identity.localID, exitID: "different", address: identity.address)
        let device = ExitIdentity(localID: "different", exitID: identity.exitID, address: identity.address)
        let renumbered = ExitIdentity(localID: identity.localID, exitID: identity.exitID, address: "100.72.0.6")
        for id in [nil, other, device, renumbered] {
            var session = try session()
            let previous = try session.evaluate(start, network: active)
            let wake = RoutingRequest(identity: id, applications: [application], rebuildTunnel: true)
            let before = live(session, vpn: .init("utun21", id?.address ?? tail.address))
            let change = try XCTUnwrap(session.update(wake, network: before, previous: previous))
            XCTAssertTrue(change.restart)
            let blocked = change.configuration
            XCTAssertEqual(blocked.state, .blocked)
            XCTAssertNil(blocked.json["route"]?["final"])
            XCTAssertEqual(blocked.json["route"]?["rules"]?.values.last,
                           ["inbound": ["tun-in"], "action": "reject"])
            XCTAssertFalse(String(decoding: try blocked.json.encoded(), as: UTF8.self).contains("Browse"))
            let waiting = RoutingRequest(identity: id, applications: [application])
            let during = live(session)
            XCTAssertNil(try session.update(waiting, network: during, previous: blocked))
            let back = live(session, vpn: .init("utun11", tail.address))
            let restored = try XCTUnwrap(session.update(start, network: back, previous: blocked))
            XCTAssertTrue(restored.restart)
            XCTAssertEqual(restored.configuration.state, .active(tunnel: "utun11", physical: "en0"))
            XCTAssertEqual(restored.configuration.json["route"], previous.json["route"])
        }
    }

    func testWakeWithDelayedWiFiAndNoExitBlocksUntilBothReturn() throws {
        var session = try session()
        let previous = try session.evaluate(start, network: active)
        let wake = RoutingRequest(identity: nil, applications: [application], rebuildTunnel: true)
        let offline = try XCTUnwrap(session.update(wake, network: none, previous: previous)).configuration
        XCTAssertEqual(offline.state, .blocked)
        XCTAssertEqual(offline.json["outbounds"], [])
        let wifiOnly = NetworkState(addresses: [local, .init("utun33", session.address)], routedInterfaces: ["en0"])
        let waiting = try XCTUnwrap(session.update(start, network: wifiOnly, previous: offline)).configuration
        XCTAssertEqual(waiting.state, .blocked)
        XCTAssertNil(waiting.json["route"]?["final"])
        let restored = live(session)
        let resumed = try XCTUnwrap(session.update(start, network: restored, previous: waiting)).configuration
        XCTAssertEqual(resumed.state, previous.state)
        XCTAssertEqual(resumed.json["route"], previous.json["route"])
    }

    func testClearSelectionDoesNotCreateCatchAllDirectRule() throws {
        let config = try session().evaluate(.init(identity: identity, applications: []), network: active)
        let rules = try XCTUnwrap(config.json["route"]?["rules"]?.values)
        XCTAssertEqual(rules.filter { $0["outbound"] == "physical" }.count, 1)
        XCTAssertEqual(rules.first?["process_path_regex"], .strings(ConfigBuilder.transports))
        XCTAssertEqual(config.json["route"]?["final"], "exit")
    }

    func testSingBoxAcceptsAllModes() throws {
        guard let executable = ProcessInfo.processInfo.environment["SING_BOX"] else {
            throw XCTSkip("Set SING_BOX to run the engine schema checks")
        }
        let session = try session()
        if let path = ProcessInfo.processInfo.environment["MACAPPSPLIT_LOOPBACK_FIXTURE"] {
            let localUser = try Session(start: start, network: active, uid: Int(getuid()))
            let fixture = try localUser.evaluate(start, network: active)
            try fixture.json.encoded().write(to: URL(fileURLWithPath: path), options: .atomic)
        }
        let ipv6 = NetworkState(addresses: [local, tail, .init("en0", "2001:db8::1"),
                                           .init("utun21", "fd7a:115c:a1e0::3")], routedInterfaces: ["en0"])
        let empty = RoutingRequest(identity: identity, applications: [])
        let offline = RoutingRequest(identity: nil, applications: [application])
        for (request, net) in [(start, active), (start, ipv6), (empty, active), (offline, active), (offline, none)] {
            let config = try session.evaluate(request, network: net)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
            try config.json.encoded().write(to: url, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: url) }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = ["check", "-c", url.path]
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
        }
    }
}
