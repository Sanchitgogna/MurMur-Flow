// swift-tools-version: 6.2
import PackageDescription

// MurMurCore is plain Swift and builds anywhere, so its logic can be tested without a Mac.
var targets: [Target] = [
    .target(name: "MurMurCore"),
    .testTarget(name: "MurMurCoreTests", dependencies: ["MurMurCore"]),
]
var dependencies: [Package.Dependency] = []
var products: [Product] = []

#if os(macOS)
dependencies = [
    // traits: [] leaves out text-to-speech and speaker labelling, which this app never uses.
    .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: [])
]
products.append(.executable(name: "MurMurFlow", targets: ["MurMurFlow"]))
targets += [
    .binaryTarget(
        name: "whisper",
        url: "https://github.com/ggml-org/whisper.cpp/releases/download/v1.9.2/whisper-v1.9.2-xcframework.zip",
        checksum: "af74fed13ea7f2d5ca2a39d9f58ec177713fafd7cab63aef4e27b79f3ceca80b"
    ),
    .target(
        name: "MurMurKit",
        dependencies: ["MurMurCore", "whisper", .product(name: "FluidAudio", package: "FluidAudio")],
        swiftSettings: [.swiftLanguageMode(.v5)]
    ),
    .executableTarget(
        name: "MurMurFlow",
        dependencies: ["MurMurCore", "MurMurKit"],
        swiftSettings: [.swiftLanguageMode(.v5)],
        linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
    ),
    .testTarget(
        name: "MurMurKitTests",
        dependencies: ["MurMurKit"],
        swiftSettings: [.swiftLanguageMode(.v5)]
    ),
]
#endif

let package = Package(
    name: "MurMurFlow",
    platforms: [.macOS(.v14)],
    products: products,
    dependencies: dependencies,
    targets: targets
)
