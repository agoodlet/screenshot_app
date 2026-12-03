// swift-tools-version:5.9
// Swift tools 5.9 => the targets compile in Swift 5 language mode, so strict
// Swift 6 data-race checking is warnings-only. See the developer guide.
import PackageDescription

// One package, three kinds of target:
// - ScreenshotCore: platform-neutral model, geometry, undo, config and shortcut
//   parsing. Foundation only; builds on macOS, Windows and Linux.
// - ScreenshotApp (macOS, AppKit/SwiftUI) and ScreenshotAppWindows (Win32/GDI+):
//   native UI per platform, both producing an executable named "ScreenshotApp".
// Each host only gets the app target it can build, so `swift build` works as-is
// on a Mac and on Windows.

var products: [Product] = [
    .library(name: "ScreenshotCore", targets: ["ScreenshotCore"]),
]

var targets: [Target] = [
    .target(
        name: "ScreenshotCore",
        path: "Sources/ScreenshotCore"
    ),
    .testTarget(
        name: "ScreenshotCoreTests",
        dependencies: ["ScreenshotCore"],
        path: "Tests/ScreenshotCoreTests"
    ),
]

#if os(macOS)
products.append(.executable(name: "ScreenshotApp", targets: ["ScreenshotApp"]))
targets.append(
    .executableTarget(
        name: "ScreenshotApp",
        dependencies: ["ScreenshotCore"],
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
)
#elseif os(Windows)
products.append(.executable(name: "ScreenshotApp", targets: ["ScreenshotAppWindows"]))
targets.append(contentsOf: [
    // GDI+ flat API declarations (WinSDK's GDIPlus module needs C++ interop).
    .target(
        name: "CGdiPlus",
        path: "Sources/CGdiPlus",
        linkerSettings: [
            .linkedLibrary("gdiplus"),
            .linkedLibrary("ole32"),
        ]
    ),
    .executableTarget(
        name: "ScreenshotAppWindows",
        dependencies: ["ScreenshotCore", "CGdiPlus"],
        path: "Sources/ScreenshotAppWindows",
        linkerSettings: [
            .linkedLibrary("user32"),
            .linkedLibrary("gdi32"),
            .linkedLibrary("shell32"),
            .linkedLibrary("comdlg32"),
            .linkedLibrary("comctl32"),
            .linkedLibrary("advapi32"),
            .linkedLibrary("dwmapi"),
            .linkedLibrary("shcore"),
            .linkedLibrary("kernel32"),
            // A GUI app: no console window. Swift emits `main`, so keep the CRT's
            // console-style entry point.
            .unsafeFlags(["-Xlinker", "/SUBSYSTEM:WINDOWS", "-Xlinker", "/ENTRY:mainCRTStartup"]),
            // Embedded manifest selecting Common Controls v6, so dialogs, buttons and
            // tooltips get the current Windows visual style instead of the Win95 one.
            .unsafeFlags([
                "-Xlinker", "/MANIFEST:EMBED",
                "-Xlinker", "/MANIFESTDEPENDENCY:type='win32' name='Microsoft.Windows.Common-Controls' version='6.0.0.0' processorArchitecture='*' publicKeyToken='6595b64144ccf1df' language='*'",
            ]),
        ]
    ),
])
#endif

let package = Package(
    name: "ScreenshotApp",
    platforms: [.macOS(.v14)], // SCScreenshotManager.captureImage needs macOS 14
    products: products,
    targets: targets
)
