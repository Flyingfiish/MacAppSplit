import Foundation

/// Tailscale как выход в интернет: работает, только пока в Tailscale выбран exit node.
/// Сам туннель (utun) есть всегда, поэтому выбор узла узнаём у CLI Tailscale (`status --json`).
public enum TailscaleStatus {
    public struct ExitNode: Equatable, Sendable {
        public var hostName: String
        public var online: Bool

        public init(hostName: String, online: Bool) {
            self.hostName = hostName
            self.online = online
        }
    }

    /// CLI: у отдельной сборки он внутри приложения, у brew — в PATH.
    static let cliPaths = [
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        "/opt/homebrew/bin/tailscale",
        "/usr/local/bin/tailscale",
    ]

    /// Выбранный exit node из вывода `tailscale status --json`; nil — не выбран (или вывод не разобрать).
    public static func exitNode(fromStatusJSON data: Data) -> ExitNode? {
        struct Peer: Decodable {
            var ID: String?
            var HostName: String?
            var DNSName: String?
            var ExitNode: Bool?
            var Online: Bool?
        }
        struct Status: Decodable {
            struct Exit: Decodable { var ID: String?; var Online: Bool? }
            var ExitNodeStatus: Exit?
            var Peer: [String: Peer]?
        }
        guard let status = try? JSONDecoder().decode(Status.self, from: data), let exit = status.ExitNodeStatus else { return nil }
        let peers = Array((status.Peer ?? [:]).values)
        let peer = peers.first { $0.ID != nil && $0.ID == exit.ID } ?? peers.first { $0.ExitNode == true }
        let name = peer?.HostName.flatMap { $0.isEmpty ? nil : $0 }
            ?? peer?.DNSName?.split(separator: ".").first.map(String.init)
            ?? "exit node"
        return ExitNode(hostName: name, online: exit.Online ?? peer?.Online ?? false)
    }

    /// Спросить CLI. Медленно (десятки–сотни мс) — только в фоне. Нет CLI или он не ответил за 5 с — nil.
    public static func read() -> ExitNode? {
        guard let cli = cliPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: cli)
        p.arguments = ["status", "--json"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: timer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        timer.cancel()
        guard p.terminationStatus == 0 else { return nil }
        return exitNode(fromStatusJSON: data)
    }
}
