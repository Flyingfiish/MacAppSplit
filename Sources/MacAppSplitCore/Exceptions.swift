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

public struct InstalledApp: Identifiable, Equatable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let bundleID: String
    public init(path: String, name: String, bundleID: String) {
        self.path = path
        self.name = name
        self.bundleID = bundleID
    }
}

/// Read only the top level and Utilities. Never walk arbitrary folders or mount a network volume.
public enum AppCatalog {
    public static var roots: [String] {
        ["/Applications", "/Applications/Utilities", NSHomeDirectory() + "/Applications",
         "/System/Applications", "/System/Applications/Utilities"]
    }

    public static func scan() -> [InstalledApp] {
        let fm = FileManager.default
        return roots.flatMap { root -> [InstalledApp] in
            guard let files = try? fm.contentsOfDirectory(atPath: root) else { return [] }
            return files.filter { $0.hasSuffix(".app") && !$0.hasPrefix(".") }
                .compactMap { app(at: root + "/" + $0) }
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func app(at path: String) -> InstalledApp? {
        guard Exceptions.accepts(path) else { return nil }
        if path.hasPrefix("/Users/"), !path.hasPrefix(NSHomeDirectory() + "/Applications/") { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        guard url.resolvingSymlinksInPath().path == path,
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
              !id.lowercased().hasPrefix("io.tailscale."), id != "io.github.flyingfiish.MacAppSplit",
              bundle.executableURL != nil else { return nil }
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        return InstalledApp(path: path, name: name, bundleID: id)
    }
}
