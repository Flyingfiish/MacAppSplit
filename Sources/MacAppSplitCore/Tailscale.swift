import Foundation

/// Per-session identity. Names, peer lists, control URLs and credentials never enter the helper.
public struct ExitIdentity: Equatable, Codable, Sendable {
    public let localID: String
    public let exitID: String
    public let address: String

    public init(localID: String, exitID: String, address: String) {
        self.localID = localID
        self.exitID = exitID
        self.address = address
    }

    var isValid: Bool {
        func validID(_ value: String) -> Bool {
            !value.isEmpty && value.utf8.count <= 128 &&
                value.utf8.allSatisfy { (33...126).contains($0) }
        }
        guard validID(localID), validID(exitID), localID != exitID,
              let ip = IPv4.parse(address) else { return false }
        return ip >> 22 == 0x64400000 >> 22 // 100.64.0.0/10
    }
}

public enum TailscaleStatus: Equatable, Sendable {
    case missingCLI
    case unavailable
    case disconnected
    case noExit
    case offline
    case unsupportedAddress
    case connected(ExitIdentity, String)

    public var identity: ExitIdentity? {
        if case .connected(let id, _) = self { return id }
        return nil
    }

    // Adapted from Splitroute's local Tailscale status reader. Never invoke this as root.
    private static let cliPaths = [
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        "/opt/homebrew/bin/tailscale",
        "/usr/local/bin/tailscale"
    ]

    public static func parse(_ data: Data) -> Self {
        struct Peer: Decodable {
            let ID: String?
            let HostName: String?
            let Online: Bool?
            let TailscaleIPs: [String]?
        }
        struct Status: Decodable {
            let BackendState: String
            let local: Peer?
            let TailscaleIPs: [String]?
            let ExitNodeStatus: Peer?
            let PeerList: [String: Peer]?

            enum CodingKeys: String, CodingKey {
                case BackendState, TailscaleIPs, ExitNodeStatus
                case local = "Self"
                case PeerList = "Peer"
            }
        }
        guard let status = try? JSONDecoder().decode(Status.self, from: data) else { return .unavailable }
        guard status.BackendState == "Running" else { return .disconnected }
        guard let exit = status.ExitNodeStatus else { return .noExit }
        guard let exitID = exit.ID, let localID = status.local?.ID else { return .unavailable }
        let peer = status.PeerList?.values.first { $0.ID == exitID }
        guard (exit.Online ?? peer?.Online) == true else { return .offline }
        let addresses = status.local?.TailscaleIPs ?? status.TailscaleIPs ?? []
        let ids = addresses.map { ExitIdentity(localID: localID, exitID: exitID, address: $0) }
            .filter(\.isValid)
        guard ids.count == 1, let id = ids.first else { return .unsupportedAddress }
        let rawName = peer?.HostName ?? exit.HostName ?? ""
        let name = String(rawName.prefix(80).filter { $0.isLetter || $0.isNumber || "-_.".contains($0) })
        return .connected(id, name.isEmpty ? "Exit Node" : name)
    }

    /// Synchronous local IPC via the installed CLI. Call on a worker, never on the main thread.
    public static func read(previous: Self? = nil) -> Self {
        guard geteuid() != 0 else { return .unavailable }
        guard let cli = cliPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return .missingCLI
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: cli)
        // Asking for all peers is only necessary to display the exit name. While routing,
        // rely on a fresh self/ExitNodeStatus response and reuse only the original label.
        task.arguments = ["status", "--json"] + (previous == nil ? [] : ["--peers=false"])
        task.environment = ProcessInfo.processInfo.environment.merging(["TAILSCALE_BE_CLI": "1"]) { _, new in new }
        let output = Pipe()
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        do { try task.run() } catch { return .unavailable }
        let timer = DispatchWorkItem {
            if task.isRunning { _ = kill(task.processIdentifier, SIGKILL) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: timer)
        defer { timer.cancel() }
        var result = Data()
        do {
            while let chunk = try output.fileHandleForReading.read(upToCount: 65_536), !chunk.isEmpty {
                result.append(chunk)
                if result.count > 16 * 1024 * 1024 {
                    if task.isRunning { task.terminate() }
                    return .unavailable
                }
            }
        } catch { return .unavailable }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return .unavailable }
        return parse(result).reusingName(from: previous)
    }

    func reusingName(from previous: Self?) -> Self {
        guard case .connected(let id, _) = self, case .connected(let lastID, let name) = previous,
              lastID == id else { return self }
        return .connected(id, name)
    }
}
