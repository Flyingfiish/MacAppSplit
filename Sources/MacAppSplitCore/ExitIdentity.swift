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

    public var isValid: Bool {
        func validID(_ value: String) -> Bool {
            !value.isEmpty && value.utf8.count <= 128 &&
                value.utf8.allSatisfy { (33...126).contains($0) }
        }
        guard validID(localID), validID(exitID), localID != exitID,
              let ip = IPv4.parse(address) else { return false }
        return ip >> 22 == 0x64400000 >> 22 // 100.64.0.0/10
    }
}
