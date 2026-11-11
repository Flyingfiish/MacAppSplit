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

    /// Что ответил CLI. `failed` — не ответил: это ничего не говорит об exit node.
    public enum Reading: Equatable, Sendable {
        case failed
        case noExitNode
        case exitNode(ExitNode)
    }

    /// CLI: у отдельной сборки он внутри приложения, у brew — в PATH.
    static let cliPaths = [
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        "/opt/homebrew/bin/tailscale",
        "/usr/local/bin/tailscale",
    ]

    /// Выбранный exit node из вывода `tailscale status --json`.
    public static func reading(fromStatusJSON data: Data) -> Reading {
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
        guard let status = try? JSONDecoder().decode(Status.self, from: data) else { return .failed }
        guard let exit = status.ExitNodeStatus else { return .noExitNode }
        let peers = Array((status.Peer ?? [:]).values)
        let peer = peers.first { $0.ID != nil && $0.ID == exit.ID } ?? peers.first { $0.ExitNode == true }
        let name = peer?.HostName.flatMap { $0.isEmpty ? nil : $0 }
            ?? peer?.DNSName?.split(separator: ".").first.map(String.init)
            ?? "exit node"
        return .exitNode(ExitNode(hostName: name, online: exit.Online ?? peer?.Online ?? false))
    }

    /// Спросить CLI. Медленно (десятки–сотни мс) — только в фоне. Нет CLI или он не ответил за 5 с — `failed`.
    public static func read() -> Reading { probe().reading }

    /// То же, плюс что именно ответил CLI — для журнала, когда exit node не виден.
    public static func probe() -> (reading: Reading, detail: String) {
        guard let cli = cliPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return (.failed, "CLI не найден")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: cli)
        p.arguments = ["status", "--json"]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (.failed, "\(cli): \(error.localizedDescription)") }
        let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: timer)
        // stderr читаем параллельно: иначе болтливый CLI упрётся в полный буфер и повиснет.
        let errBox = DataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { errBox.data = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        group.wait()
        timer.cancel()
        let stderr = String(decoding: errBox.data.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard p.terminationStatus == 0 else {
            return (.failed, "\(cli) код \(p.terminationStatus), \(data.count) байт; stderr: \(stderr)")
        }
        let reading = reading(fromStatusJSON: data)
        switch reading {
        case .failed: return (reading, "не JSON, \(data.count) байт: \(String(decoding: data.prefix(200), as: UTF8.self))")
        case .noExitNode: return (reading, "exit node не выбран (\(data.count) байт)")
        case .exitNode(let n): return (reading, "exit node \(n.hostName), online \(n.online)")
        }
    }

    private final class DataBox: @unchecked Sendable { var data = Data() }
}
