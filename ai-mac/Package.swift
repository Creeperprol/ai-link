// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AILinkMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "AILinkMacCore",
            targets: ["AILinkMacCore"]
        ),
        .executable(
            name: "AILinkMacApp",
            targets: ["AILinkMacApp"]
        )
    ],
    targets: [
        .target(
            name: "AILinkMacCore"
        ),
        .executableTarget(
            name: "AILinkMacApp",
            dependencies: ["AILinkMacCore"],
            resources: [.copy("Sounds")]
        ),
        .testTarget(
            name: "AILinkMacCoreTests",
            dependencies: ["AILinkMacCore"]
        )
    ]
)
