// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ChengYing",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "ChengYingCore",
            targets: ["ChengYingCore"]
        ),
        .executable(
            name: "ChengYing",
            targets: ["ChengYingApp"]
        )
    ],
    targets: [
        .target(
            name: "ChengYingCore",
            path: "Sources/ChengYingCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("ImageIO"),
                .linkedFramework("Network"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("Vision")
            ]
        ),
        .executableTarget(
            name: "ChengYingApp",
            dependencies: ["ChengYingCore"],
            path: "Sources/ChengYingApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreImage"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(
            name: "ChengYingTests",
            dependencies: ["ChengYingCore"],
            path: "Tests/ChengYingTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
