import Foundation

/// Small, deterministic subset of Splitroute's TUN configuration. No controllers, DNS overrides,
/// imported configuration, log files, probes, remote assets, endpoints or unbound routes.
enum ConfigBuilder {
    static let bypassNetworks = [
        "10.0.0.0/8", "127.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16",
        "100.64.0.0/10", "224.0.0.0/4", "255.255.255.255/32",
        "::1/128", "fe80::/10", "fc00::/7", "ff00::/8"
    ]

    // Keep the installed VPN's own transport out of recursive routing, even while blocked.
    // The extension generally already has an OS-scoped route. Never match just a process name.
    static let transports = [
        #"^/Library/SystemExtensions/[a-fA-F0-9-]{36}/io\.tailscale\.ipn\.macsys\.network-extension\.systemextension/Contents/MacOS/io\.tailscale\.ipn\.macsys\.network-extension$"#,
        #"^/Applications/Tailscale\.app/Contents/PlugIns/IPNExtension\.appex/Contents/MacOS/IPNExtension$"#
    ]

    static func build(address: String, tunnel: String?, network: NetworkState,
                      patterns: [String], uid: Int) throws -> Configuration {
        guard let ip = IPv4.parse(address) else { throw SessionFailure.noAddress }
        let address6 = NetworkState.ipv6Prefix(for: ip) + ":1/126"
        let inbound: JSONValue = [
            "type": "tun", "tag": "tun-in", "stack": "gvisor",
            "address": .strings([address + "/30", address6]),
            "mtu": 1400, "auto_route": true, "strict_route": false,
            "dns_mode": "disabled", "route_exclude_address": .strings(bypassNetworks)
        ]
        var rules = [JSONValue]()
        var outbounds = [JSONValue]()
        if let physical = network.physical {
            outbounds.append(["type": "direct", "tag": "physical", "bind_interface": .string(physical)])
            rules.append([
                "process_path_regex": .strings(transports),
                "action": "route", "outbound": "physical"
            ])
        }

        let state: SessionState
        var route: [String: JSONValue] = ["find_process": true]
        if let tunnel, let physical = network.physical {
            state = .active(tunnel: tunnel, physical: physical)
            outbounds.append(["type": "direct", "tag": "exit", "bind_interface": .string(tunnel)])
            if !patterns.isEmpty {
                // Both the path and the logged-in UID must match. Unknown owners take the exit.
                let match: [String: JSONValue] = [
                    "process_path_regex": .strings(patterns), "user_id": .array([.int(uid)])
                ]
                if !network.hasIPv6(physical, tailscale: false) {
                    var v6 = match
                    v6["ip_version"] = 6
                    v6["action"] = "reject"
                    rules.append(.object(v6))
                }
                var bypass = match
                bypass["action"] = "route"
                bypass["outbound"] = "physical"
                rules.append(.object(bypass))
            }
            if !network.hasIPv6(tunnel, tailscale: true) {
                rules.append(["ip_version": 6, "action": "reject"])
            }
            route["final"] = "exit"
        } else {
            state = .blocked
            // No matched apps while paused. Every packet from our only inbound hits this reject.
            rules.append(["inbound": ["tun-in"], "action": "reject"])
        }
        route["rules"] = .array(rules)
        return Configuration(state: state, bindings: network.bindings(tunnel: tunnel), json: [
            "log": ["disabled": true],
            "inbounds": .array([inbound]), "outbounds": .array(outbounds),
            "route": .object(route)
        ])
    }
}
