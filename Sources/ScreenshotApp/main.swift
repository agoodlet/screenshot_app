import AppKit

// Manual entry point instead of a SwiftUI `App`: a menu-bar-only utility has no
// main window scene, and owning NSApplication directly makes the lifecycle explicit.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    // .accessory = no Dock icon, no app menu bar. LSUIElement in Info.plist does the
    // same at launch time; setting it here too keeps `swift run` behaving the same.
    app.setActivationPolicy(.accessory)
    // NSApplication.delegate is weak, so keep the delegate alive for the process lifetime.
    withExtendedLifetime(delegate) {
        app.run()
    }
}
