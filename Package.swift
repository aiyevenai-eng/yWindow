// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "yWindow",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic: layout engine, eligibility, strip inset, undo records/store, verification. Foundation only.
        .target(name: "YWCore", path: "Sources/YWCore"),
        // System layer: CG/AX snapshot, the only AX write code (gated), apply/rollback/undo.
        .target(
            name: "YWSystem",
            dependencies: ["YWCore"],
            path: "Sources/YWSystem",
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("ApplicationServices")]
        ),
        .executableTarget(
            name: "ywprobe",
            dependencies: ["YWCore", "YWSystem"],
            path: "Sources/ywprobe",
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("ApplicationServices")]
        ),
        // Project-owned test windows for live tests (AppKit, CLT only). Never touches other apps.
        .executableTarget(
            name: "ywtestwin",
            path: "Sources/ywtestwin",
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        .executableTarget(
            name: "yWindowApp",
            dependencies: ["YWCore", "YWSystem"],
            path: "Sources/yWindowApp",
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreGraphics"),
            ]
        ),
        .executableTarget(
            name: "ywcore-tests",
            dependencies: ["YWCore"],
            path: "Sources/ywcore-tests"
        ),
        .testTarget(
            name: "YWCoreTests", dependencies: ["YWCore"], path: "Tests/YWCoreTests",
            // CLT-only setup: swift-testing ships in CommandLineTools but is not on the default search path
            swiftSettings: [.unsafeFlags(["-F", "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"])],
            linkerSettings: [.unsafeFlags(["-F", "/Library/Developer/CommandLineTools/Library/Developer/Frameworks",
                                           "-Xlinker", "-rpath", "-Xlinker", "/Library/Developer/CommandLineTools/Library/Developer/Frameworks",
                                           "-Xlinker", "-rpath", "-Xlinker", "/Library/Developer/CommandLineTools/Library/Developer/usr/lib"])]
        ),
    ]
)
