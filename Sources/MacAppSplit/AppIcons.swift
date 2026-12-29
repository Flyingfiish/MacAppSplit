import Foundation
import ImageIO
import UniformTypeIdentifiers
import MacAppSplitDesktop

/// Icon Services can wait indefinitely for an XPC reply. Read only a bundle's own local ICNS,
/// off the main actor, and keep a small PNG thumbnail in memory. Never launch the app.
actor AppIcons {
    static let shared = AppIcons()
    private let cache = NSCache<NSString, NSData>()

    private init() {
        cache.countLimit = 256
        cache.totalCostLimit = 8 * 1024 * 1024
    }

    func thumbnail(for app: InstalledApp) -> Data? {
        let key = (app.path + "\n" + app.bundleID) as NSString
        if let result = cache.object(forKey: key) { return result as Data }
        guard !Task.isCancelled,
              let bundle = Bundle(url: URL(fileURLWithPath: app.path, isDirectory: true)),
              bundle.bundleIdentifier == app.bundleID else { return nil }

        let resources = bundle.bundleURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        let info = bundle.infoDictionary
        let names = [info?["CFBundleIconFile"] as? String, info?["CFBundleIconName"] as? String, "AppIcon"]
        for name in names.compactMap({ $0 }) {
            guard !Task.isCancelled, let file = Self.iconFile(name, in: resources),
                  let data = Self.decode(file) else { continue }
            cache.setObject(data as NSData, forKey: key, cost: data.count)
            return data
        }
        return nil
    }

    static func iconFile(_ name: String, in directory: URL) -> URL? {
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\0") else { return nil }
        let filename = name.lowercased().hasSuffix(".icns") ? name : name + ".icns"
        let url = directory.appendingPathComponent(filename, isDirectory: false)
        guard url.resolvingSymlinksInPath().path == url.path,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, (8...8_388_608).contains(size)
        else { return nil }
        return url
    }

    private static func decode(_ file: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 8_388_608),
              data.starts(with: "icns".utf8),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard (1...64).contains(count) else { return nil }
        var best = 0
        var distance = Int.max
        for index in 0..<count {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]
            guard let size = properties?[kCGImagePropertyPixelWidth as String] as? Int,
                  (1...4096).contains(size) else { continue }
            let delta = size >= 72 ? size - 72 : 4096 - size
            if delta < distance { best = index; distance = delta }
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceThumbnailMaxPixelSize: 96]
        let output = NSMutableData()
        guard distance < Int.max,
              let image = CGImageSourceCreateThumbnailAtIndex(source, best, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
