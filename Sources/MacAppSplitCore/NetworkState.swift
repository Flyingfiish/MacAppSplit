import Foundation
#if os(macOS)
import SystemConfiguration
#endif

enum IPv4 {
    static func parse(_ s: String) -> UInt32? {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var result: UInt32 = 0
        for part in parts {
            guard let byte = UInt8(part), String(byte) == part else { return nil }
            result = (result << 8) | UInt32(byte)
        }
        return result
    }
}

public struct InterfaceAddress: Hashable, Sendable {
    public let name: String
    public let address: String
    public let prefix: Int
    public let index: UInt32

    public init(_ name: String, _ address: String, prefix: Int = 32, index: UInt32 = 0) {
        self.name = name
        self.address = address
        self.prefix = prefix
        self.index = index
    }
}

/// Adapted from Splitroute's NetworkState. Do not select an arbitrary VPN service or a default route.
public struct NetworkState: Equatable, Sendable {
    public let addresses: [InterfaceAddress]
    public let physical: String?

    public init(addresses: [InterfaceAddress], routedInterfaces: [String]) {
        self.addresses = addresses
        physical = routedInterfaces.first { name in
            Self.interface(name, prefix: "en") && addresses.contains {
                $0.name == name && IPv4.parse($0.address) != nil &&
                !$0.address.hasPrefix("169.254.") && $0.address != "0.0.0.0"
            }
        }
    }

    private static func interface(_ name: String, prefix: String) -> Bool {
        let digits = name.utf8.dropFirst(prefix.utf8.count)
        return name.hasPrefix(prefix) && (1...6).contains(digits.count) && digits.allSatisfy { (48...57).contains($0) }
    }

    public func tunnel(for identity: ExitIdentity?) -> String? {
        guard let identity, identity.isValid else { return nil }
        let matches = Set(addresses.filter { $0.address == identity.address }.map(\.name))
        guard matches.count == 1, let name = matches.first, Self.interface(name, prefix: "utun") else { return nil }
        return name
    }

    public func hasTunnel(address: String) -> Bool {
        addresses.contains { $0.address == address && Self.interface($0.name, prefix: "utun") }
    }

    // Darwin can reuse a utun name or move en0 onto a new network without
    // changing the generated rules. Ignore our own TUN and temporary IPv6 addresses.
    func bindings(tunnel: String?) -> Set<InterfaceAddress> {
        Set(addresses.filter {
            ($0.name == physical || $0.name == tunnel) && IPv4.parse($0.address) != nil
        })
    }

    func hasIPv6(_ name: String, tailscale: Bool) -> Bool {
        addresses.contains {
            guard $0.name == name else { return false }
            if tailscale { return $0.address.hasPrefix("fd7a:115c:a1e0:") }
            guard $0.address.contains(":"), let part = $0.address.split(separator: ":").first,
                  let high = UInt16(part, radix: 16) else { return false }
            return (0x2000...0x3fff).contains(high)
        }
    }

    // Each candidate has a separate local IPv6 subnet, including during a reload. Do not
    // reuse the well-known example subnet that other sing-box clients commonly install.
    static func ipv6Prefix(for ip: UInt32) -> String {
        "fdb8:40ae:546c:\(String(ip >> 16, radix: 16)):"
    }

    /// Called at creation and on policy changes. Never take over another tunnel's address.
    public var freeAddress: String? { freeAddress(excluding: nil) }

    func freeAddress(excluding previous: String?) -> String? {
        ["198.18.0.1", "198.19.254.1", "203.0.113.1", "192.0.2.1"].first { candidate in
            guard candidate != previous, let ip = IPv4.parse(candidate) else { return false }
            let prefix6 = Self.ipv6Prefix(for: ip)
            return !addresses.contains { item in
                if item.address.hasPrefix(prefix6) { return true }
                guard let other = IPv4.parse(item.address) else { return false }
                let bits = max(0, min(30, item.prefix))
                return (ip ^ other) >> (32 - bits) == 0
            }
        }
    }

    #if os(macOS)
    public static func current() -> Self {
        var addresses = [InterfaceAddress]()
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return Self(addresses: [], routedInterfaces: []) }
        defer { freeifaddrs(head) }
        var next = head
        while let item = next?.pointee {
            next = item.ifa_next
            guard item.ifa_flags & UInt32(IFF_UP) != 0, let addr = item.ifa_addr else { continue }
            let name = String(cString: item.ifa_name)
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            var prefix = 32
            if addr.pointee.sa_family == UInt8(AF_INET) {
                var ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                guard inet_ntop(AF_INET, &ip, &buffer, socklen_t(buffer.count)) != nil else { continue }
                if let mask = item.ifa_netmask {
                    prefix = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                        $0.pointee.sin_addr.s_addr.nonzeroBitCount
                    }
                }
            } else if addr.pointee.sa_family == UInt8(AF_INET6) {
                var ip = addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                guard inet_ntop(AF_INET6, &ip, &buffer, socklen_t(buffer.count)) != nil else { continue }
                prefix = 128
            } else { continue }
            let text = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            addresses.append(InterfaceAddress(name, text, prefix: prefix, index: if_nametoindex(item.ifa_name)))
        }
        return Self(addresses: addresses, routedInterfaces: routedInterfaces())
    }

    private static func routedInterfaces() -> [String] {
        guard let store = SCDynamicStoreCreate(nil, "MacAppSplit" as CFString, nil, nil) else { return [] }
        let setup = SCDynamicStoreCopyValue(store, "Setup:/Network/Global/IPv4" as CFString) as? [String: Any]
        var order = setup?["ServiceOrder"] as? [String] ?? []
        let keys = SCDynamicStoreCopyKeyList(store, "State:/Network/Service/[^/]+/IPv4" as CFString) as? [String] ?? []
        for key in keys.sorted() {
            let parts = key.components(separatedBy: "/")
            guard parts.count == 5 else { continue }
            if !order.contains(parts[3]) { order.append(parts[3]) }
        }
        return order.compactMap { id in
            let key = "State:/Network/Service/\(id)/IPv4"
            guard let state = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any],
                  let router = state["Router"] as? String, IPv4.parse(router) != nil else { return nil }
            return state["InterfaceName"] as? String
        }
    }
    #endif
}
