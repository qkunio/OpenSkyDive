// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenSkyDive",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "OpenSkyDiveCore",
            targets: ["OpenSkyDiveCore"]
        ),
        .executable(
            name: "OpenSkyDiveApp",
            targets: ["OpenSkyDiveApp"]
        )
    ],
    targets: [
        .target(
            name: "OpenSkyDiveCore",
            path: "Sources/OpenSkyDiveCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("Carbon"),
                .linkedFramework("ImageIO"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Network"),
                .linkedFramework("Accelerate"),
                .linkedFramework("Security")
            ]
        ),
        .executableTarget(
            name: "OpenSkyDiveApp",
            dependencies: ["OpenSkyDiveCore"],
            path: "Sources/OpenSkyDiveApp",
            exclude: ["Assets"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "OpenSkyDiveCoreTests",
            dependencies: ["OpenSkyDiveCore"],
            path: "Tests/OpenSkyDiveCoreTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
