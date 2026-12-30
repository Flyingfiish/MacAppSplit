import Foundation

public struct RoutingRequest: Codable, Equatable, Sendable {
    public let identity: ExitIdentity?
    public let applications: [String]
    public let rebuildTunnel: Bool

    public init(identity: ExitIdentity?, applications: [String], rebuildTunnel: Bool = false) {
        self.identity = identity
        self.applications = applications
        self.rebuildTunnel = rebuildTunnel
    }
}

public enum Command: Codable, Sendable, Equatable {
    case apply(RoutingRequest)
    case stop
}

public enum SessionFailure: String, Error, Codable, Equatable, Sendable {
    case invalidRequest, noTunnel, noInterface, noAddress, busy, integrity, unavailable
    case authorization, unsupported, config, engine, interrupted
}

public enum SessionState: Codable, Equatable, Sendable {
    case active(tunnel: String, physical: String)
    case blocked
    case stopped
    case failed(SessionFailure)
}

/// Immutable authority for one session. Only the original tailnet device and exit can reactivate it.
public struct Session: Sendable {
    public private(set) var address: String
    let pinned: ExitIdentity
    let uid: Int

    public init(start: RoutingRequest, network: NetworkState, uid: Int) throws {
        guard (1...Int(Int32.max)).contains(uid) else { throw SessionFailure.invalidRequest }
        guard let identity = start.identity, network.tunnel(for: identity) != nil else { throw SessionFailure.noTunnel }
        guard network.physical != nil else { throw SessionFailure.noInterface }
        guard let ip = network.freeAddress else { throw SessionFailure.noAddress }
        self.pinned = identity
        self.uid = uid
        self.address = ip
    }

    public func evaluate(_ request: RoutingRequest, network: NetworkState) throws -> Configuration {
        guard request.applications.count <= Exceptions.limit else { throw SessionFailure.invalidRequest }
        let patterns = try Set(request.applications).sorted().map { path in
            guard let pattern = Exceptions.pattern(for: path) else { throw SessionFailure.invalidRequest }
            return pattern
        }
        let tunnel = pinned == request.identity ? network.tunnel(for: request.identity) : nil
        return try ConfigBuilder.build(address: address, tunnel: tunnel, network: network, patterns: patterns, uid: uid)
    }

    /// Alternate free subnets on reload. The new utun address provides a local acknowledgement
    /// without a probe, a controller port or a readable log. Keep the same address on a heartbeat.
    public mutating func update(_ request: RoutingRequest, network: NetworkState,
                                previous: Configuration?, workerRunning: Bool = true) throws -> EngineChange? {
        let next = try evaluate(request, network: network)
        guard let previous else { return EngineChange(configuration: next, restart: false) }
        // A live process and an unchanged policy do not prove the old TUN still routes
        // after sleep. Always evaluate the pinned identity before choosing a replacement.
        let restart = request.rebuildTunnel || !workerRunning || !network.hasTunnel(address: address)
            || next.bindings != previous.bindings
        guard restart || next != previous else { return nil }
        guard let ip = network.freeAddress(excluding: address) else { throw SessionFailure.noAddress }
        address = ip
        return try EngineChange(configuration: evaluate(request, network: network), restart: restart)
    }
}

public struct EngineChange: Equatable, Sendable {
    public let configuration: Configuration
    public let restart: Bool
}

public struct Configuration: Equatable, Sendable {
    public let state: SessionState
    let bindings: Set<InterfaceAddress>
    public let json: JSONValue
}

public enum Greeting: Codable, Equatable, Sendable {
    case ready, failure(SessionFailure)
}
