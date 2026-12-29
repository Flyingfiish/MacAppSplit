// swift-tools-version: 6.0
import PackageDescription

var products: [Product] = []
var targets: [Target] = [
    .target(name: "LocalChannel"),
    .target(
        name: "MacAppSplitCore",
        dependencies: ["LocalChannel"],
        linkerSettings: [.linkedFramework("SystemConfiguration", .when(platforms: [.macOS]))]
    ),
    .testTarget(name: "MacAppSplitCoreTests", dependencies: ["MacAppSplitCore"])
]

// Linux can exercise the exact same policy generator, parser and IPC without an SDK or root.
#if os(macOS)
products += [
    .executable(name: "MacAppSplit", targets: ["MacAppSplit"]),
    .executable(name: "macappsplit-session", targets: ["MacAppSplitSession"])
]
targets += [
    .executableTarget(name: "MacAppSplit", dependencies: ["MacAppSplitCore"]),
    .executableTarget(name: "MacAppSplitSession", dependencies: ["MacAppSplitCore", "LocalChannel"]),
    .testTarget(name: "MacAppSplitAppTests", dependencies: ["MacAppSplit", "MacAppSplitCore"])
]
#endif

let package = Package(
    name: "MacAppSplit",
    platforms: [.macOS(.v15)],
    products: products,
    targets: targets
)
