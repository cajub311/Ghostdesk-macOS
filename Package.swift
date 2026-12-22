// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Ghostdesk",
    platforms: [.macOS(.v14)],
    targets: [
        .binaryTarget(name: "GhosttyKit", path: "Vendor/GhosttyKit.xcframework"),
        .executableTarget(
            name: "Ghostdesk", dependencies: ["GhosttyKit"], path: "Sources/Ghostdesk",
            linkerSettings: [.linkedLibrary("c++")] + [
                "AppKit", "WebKit", "Metal", "MetalKit", "CoreText", "CoreGraphics", "CoreVideo",
                "QuartzCore", "IOSurface", "Carbon", "CoreImage",
            ].map { .linkedFramework($0) }),
    ]
)
