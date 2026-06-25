// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DinoBanner",
    platforms: [.macOS(.v12)],
    targets: [
        .executableTarget(
            name: "DinoBanner",
            path: "Sources/DinoBanner",
            resources: [
                .copy("dino_notice.png"),
                .copy("dino_notice_empty.png"),
            ]
        )
    ]
)
