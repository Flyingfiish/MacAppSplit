import Foundation

/// The helper treats paths as data only. It never opens an app or runs an executable from a request.
public enum Exceptions {
    public static let limit = 100

    public static func accepts(_ path: String) -> Bool {
        guard path.hasPrefix("/"), path.hasSuffix(".app"), path.utf8.count <= 768,
              !path.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
              }) else { return false }

        let parts = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
              let last = parts.last, last.count > 4,
              !parts.dropLast().contains(where: { $0.hasSuffix(".app") }),
              !["macappsplit.app", "tailscale.app"].contains(last.lowercased()) else { return false }

        if parts.first == "Applications" { return true }
        if parts.first == "System", parts.count > 2, parts[1] == "Applications" { return true }
        return parts.count > 3 && parts.first == "Users" && parts[2] == "Applications"
    }

    /// Literal RE2 prefix including the directory separator. Escape scalars, even in grapheme clusters.
    public static func pattern(for path: String) -> String? {
        guard accepts(path) else { return nil }
        var escaped = "^"
        let special = CharacterSet(charactersIn: "\\.+*?()|[]{}^$")
        for scalar in path.unicodeScalars {
            if special.contains(scalar) { escaped.append("\\") }
            escaped.unicodeScalars.append(scalar)
        }
        return escaped + "/"
    }
}
