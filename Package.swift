// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "yWindow",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "ywprobe",
            path: "Sources/ywprobe",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
            ]
        )
    ]
)
