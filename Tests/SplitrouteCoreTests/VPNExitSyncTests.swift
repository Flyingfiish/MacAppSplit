import Foundation
import Testing
@testable import SplitrouteCore

struct VPNExitSyncTests {
    static func vpn(_ service: String, _ name: String, autoConnect: Bool? = nil, fallback: String? = nil) -> Exit {
        Exit(id: "vpn-" + service.lowercased(), name: name, kind: .vpnApp(serviceID: service), fallbackID: fallback, autoConnect: autoConnect)
    }
    static func route(_ app: String, _ exit: String) -> AppRoute {
        AppRoute(bundleID: app, name: app, path: "/Applications/\(app).app", exitID: exit)
    }

    @Test func reinstalledVPNTakesOverRoutesRulesAndSettings() {
        let old = Self.vpn("OLD", "Tailscale", autoConnect: true)
        var p = Profile(
            exits: [Self.vpn("AIR", "AIRLINK VPN"), old],
            routes: [Self.route("Chrome", old.id), Self.route("WeChat", Exit.directID)],
            defaultExitID: old.id,
            rules: [Rule(kind: .domain, values: ["github.com"], exitID: old.id)],
            presets: [RulePreset(id: "gfw", enabled: true, exitID: old.id)]
        )
        let moves = p.reconcileVPNExits(services: [
            VPNServiceInfo(id: "AIR", name: "AIRLINK VPN"),
            VPNServiceInfo(id: "NEW", name: "Tailscale", interface: "utun4"),
        ])
        #expect(moves == ["vpn-old": "vpn-new"])
        #expect(p.exits.map(\.id) == ["vpn-air", "vpn-new"])
        #expect(p.exits[1].kind == .vpnApp(serviceID: "NEW"))
        #expect(p.exits[1].autoConnect == true)
        #expect(p.routes.map(\.exitID) == ["vpn-new", Exit.directID])
        #expect(p.rules[0].exitID == "vpn-new")
        #expect(p.presets[0].exitID == "vpn-new")
        #expect(p.defaultExitID == "vpn-new")
    }

    @Test func duplicatesMergeIntoOneExit() {
        let olds = ["Z1", "Z2", "Z3", "Z4"].map { Self.vpn($0, "ZoogVPN") }
        var p = Profile(exits: olds, routes: [Self.route("WhatsApp", "vpn-z2"), Self.route("Telegram", "vpn-z4")])
        p.reconcileVPNExits(services: [VPNServiceInfo(id: "Z5", name: "zoogvpn")])
        #expect(p.exits.map(\.id) == ["vpn-z5"])
        #expect(p.routes.allSatisfy { $0.exitID == "vpn-z5" })
    }

    @Test func vanishedExitWithoutReferencesIsRemoved() {
        var p = Profile(exits: [Self.vpn("AIR", "AIRLINK VPN"), Self.vpn("P", "ProtonVPN"), Self.vpn("E", "ExpressVPN")])
        p.reconcileVPNExits(services: [VPNServiceInfo(id: "AIR", name: "AIRLINK VPN")])
        #expect(p.exits.map(\.id) == ["vpn-air"])
    }

    @Test func vanishedExitWithReferencesStays() {
        var p = Profile(exits: [Self.vpn("P", "ProtonVPN"), Self.vpn("E", "ExpressVPN")],
                        routes: [Self.route("Safari", "vpn-p")])
        p.reconcileVPNExits(services: [VPNServiceInfo(id: "AIR", name: "AIRLINK VPN")], alsoReferenced: ["vpn-e"])
        #expect(p.exits.map(\.id) == ["vpn-p", "vpn-e"])
        #expect(p.routes[0].exitID == "vpn-p")
    }

    @Test func fallbackPointingAtVanishedExitIsReferenceAndMoves() {
        var p = Profile(exits: [Self.vpn("AIR", "AIRLINK VPN", fallback: "vpn-old"), Self.vpn("OLD", "Tailscale")])
        p.reconcileVPNExits(services: [VPNServiceInfo(id: "AIR", name: "AIRLINK VPN"), VPNServiceInfo(id: "NEW", name: "Tailscale")])
        #expect(p.exits[0].fallbackID == "vpn-new")
    }

    @Test func disconnectedServiceAndOwnConfigsAreUntouched() {
        let proxy = Exit(id: "cfg", name: "Мой сервер", kind: .proxy(.shadowsocks(Shadowsocks(server: "1.2.3.4", port: 8388, method: "aes-256-gcm", password: "x"))))
        let p0 = Profile(exits: [Self.vpn("AIR", "AIRLINK VPN"), proxy])
        var p = p0
        let moves = p.reconcileVPNExits(services: [VPNServiceInfo(id: "AIR", name: "AIRLINK VPN", interface: nil)])
        #expect(moves.isEmpty)
        #expect(p == p0)
    }

    @Test func retargetToAutoClearsFallback() {
        var p = Profile(exits: [Self.vpn("AIR", "AIRLINK VPN", fallback: "vpn-p"), Self.vpn("P", "ProtonVPN")],
                        routes: [Self.route("Safari", "vpn-p")])
        p.retargetExit(from: "vpn-p", to: Exit.autoID)
        #expect(p.exits[0].fallbackID == nil)
        #expect(p.routes[0].exitID == Exit.autoID)
    }

    @Test func scenariosFollowTheMove() {
        var store = ScenarioStore(scenarios: [
            Scenario(id: "o", name: "Офис", capturing: Profile(routes: [Self.route("Chrome", "vpn-old")])),
        ])
        #expect(store.referencedExitIDs(among: ["vpn-old", "vpn-x"]) == ["vpn-old"])
        store.retargetExit(from: "vpn-old", to: "vpn-new")
        #expect(store.scenarios[0].routes[0].exitID == "vpn-new")
    }
}
