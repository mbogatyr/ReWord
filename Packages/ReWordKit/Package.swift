// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ReWordKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ReWordKit", targets: ["ReWordKit"]),
    ],
    targets: [
        .target(name: "ReWordKit"),
        .testTarget(
            name: "ReWordKitTests",
            dependencies: ["ReWordKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
