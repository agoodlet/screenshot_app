import AppKit
import CoreGraphics

/// Screen Recording is a TCC (Transparency, Consent & Control) permission.
/// TCC remembers the decision per code-signing identity, not per path.
enum ScreenRecordingPermission {
    /// Returns true if we may capture now. Otherwise asks/explains and returns false.
    @MainActor
    static func ensureAccess() -> Bool {
        // Preflight: checks the TCC database, never shows UI.
        if CGPreflightScreenCaptureAccess() { return true }

        // Request: the first time ever, shows the system prompt and returns false
        // immediately (the grant only applies after the app relaunches). On later
        // calls it shows nothing and just returns the current state.
        if CGRequestScreenCaptureAccess() { return true }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Screen Recording permission needed"
        alert.informativeText = """
        Turn on Screenshot App in System Settings › Privacy & Security › Screen & System Audio Recording, \
        then quit and reopen Screenshot App.
        """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        return false
    }
}
