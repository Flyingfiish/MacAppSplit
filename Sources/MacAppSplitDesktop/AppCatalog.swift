import Foundation
import MacAppSplitCore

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
