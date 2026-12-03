// swift-tools-version:5.9
// Swift tools 5.9 => the target compiles in Swift 5 language mode, so strict
// Swift 6 data-race checking is warnings-only. See the developer guide.
import PackageDescription

let package = Package(
    name: "ScreenshotApp",
    platforms: [.macOS(.v14)], // SCScreenshotManager.captureImage needs macOS 14
    targets: [
        .executableTarget(
            name: "ScreenshotApp",
            path: "Sources/ScreenshotApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("CoreImage"),
            ]
        )
    ]
)
