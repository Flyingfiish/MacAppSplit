import Foundation
import LocalChannel

/// A one-use endpoint scoped to one user's login, not a local TCP service.
/// All operations are synchronous. Each side owns its channel on a single worker.
public final class SessionListener {
    public let path: String
    private let directory: String
    private var descriptor: Int32 = -1

    public init() throws {
        var template = Array("/tmp/macappsplit.XXXXXX".utf8CString)
        // mkdtemp requires exactly six trailing Xs on Darwin.
        guard let created = template.withUnsafeMutableBufferPointer({ buffer -> String? in
            guard let p = mkdtemp(buffer.baseAddress!) else { return nil }
            return String(cString: p)
        }) else { throw SessionError.unavailable }
        directory = created
        path = created + "/control"
        descriptor = mas_listen(path)
        if descriptor < 0 {
            _ = unlink(path)
            _ = rmdir(directory)
            throw SessionError.unavailable
        }
    }

    private func closeListener() {
        guard descriptor >= 0 else { return }
        mas_close(descriptor)
        descriptor = -1
        _ = unlink(path)
        _ = rmdir(directory)
    }

    deinit { closeListener() }

    public func accept(owner: uid_t, timeout: Int32 = 12_000) throws -> SessionChannel {
        guard descriptor >= 0 else { throw SessionError.unavailable }
        defer { closeListener() }
        return try SessionChannel(descriptor: mas_accept(descriptor, owner, timeout))
    }
}

public enum SessionError: Error, Equatable, Sendable {
    case unavailable, interrupted, invalidMessage
    case connection(Int32)
}

public final class SessionChannel {
    private static let maximum = 131_072
    private let descriptor: Int32

    fileprivate init(descriptor: Int32) throws {
        guard descriptor >= 0 else { throw SessionError.connection(errno) }
        self.descriptor = descriptor
    }

    public convenience init(path: String, owner: uid_t, pid: pid_t) throws {
        guard pid > 0 else { throw SessionError.unavailable }
        try self.init(descriptor: mas_connect(path, owner, pid))
    }

    deinit { mas_close(descriptor) }

    /// Only call in a helper process that exits when this channel closes.
    public func endOnTerminationSignal() throws {
        guard mas_watch_termination(descriptor) == 0 else { throw SessionError.unavailable }
    }

    public func send<T: Encodable>(_ value: T, timeout: Int32 = 5_000) throws {
        let data = try JSONEncoder().encode(value)
        guard (1...Self.maximum).contains(data.count) else { throw SessionError.invalidMessage }
        var length = UInt32(data.count).bigEndian
        guard mas_write(descriptor, &length, 4, timeout) == 0,
              data.withUnsafeBytes({ mas_write(descriptor, $0.baseAddress, $0.count, timeout) }) == 0
        else { throw SessionError.interrupted }
    }

    public func receive<T: Decodable>(_ type: T.Type, timeout: Int32 = 15_000) throws -> T {
        var length: UInt32 = 0
        guard mas_read(descriptor, &length, 4, timeout) == 0 else { throw SessionError.interrupted }
        let count = Int(UInt32(bigEndian: length))
        guard (1...Self.maximum).contains(count) else { throw SessionError.invalidMessage }
        var data = Data(count: count)
        guard data.withUnsafeMutableBytes({ mas_read(descriptor, $0.baseAddress, $0.count, timeout) }) == 0
        else { throw SessionError.interrupted }
        return try JSONDecoder().decode(type, from: data)
    }
}

/// Transfer one fixed-size executable from the unprivileged GUI. The privileged side verifies
/// its pinned SHA-256 before writing it. No path supplied by a client is opened as root.
extension SessionChannel {
    public static let engineSize = 76_543_970
    public static let engineDigest = "031dab3f8884f668a74c3117e94f5dc1af01130ee6034b1a3a358fbc39e06345"

    public func sendEngine(_ bytes: Data) throws {
        guard bytes.count == Self.engineSize else { throw SessionFailure.integrity }
        guard bytes.withUnsafeBytes({ mas_write(descriptor, $0.baseAddress, $0.count, 15_000) }) == 0
        else { throw SessionError.interrupted }
    }

    public func receiveEngine() throws -> Data {
        var bytes = Data(count: Self.engineSize)
        guard bytes.withUnsafeMutableBytes({ mas_read(descriptor, $0.baseAddress, $0.count, 15_000) }) == 0
        else { throw SessionError.interrupted }
        return bytes
    }
}

#if os(macOS)
import CryptoKit

extension SessionChannel {
    public static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
#endif
