// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ReWordKit",
    defaultLocalization: "ru",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ReWordKit", targets: ["ReWordKit"]),
    ],
    targets: [
        .target(
            name: "ReWordKit",
            resources: [.process("Localizable.xcstrings")]
        ),
        .testTarget(
            name: "ReWordKitTests",
            dependencies: ["ReWordKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
