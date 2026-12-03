import AppKit

/// Borderless, transparent, full-screen window that floats above everything
/// (including full-screen apps and the menu bar) while the user picks a region.
final class SelectionOverlayWindow: NSWindow {
    init(screen: NSScreen) {
        // contentRect is in global screen coordinates (points, bottom-left of the primary display).
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)

        level = .screenSaver          // above menu bar, Dock and normal/floating windows
        isOpaque = false              // allow per-pixel alpha
        backgroundColor = .clear      // the view paints the dimming itself
        hasShadow = false
        ignoresMouseEvents = false
        isReleasedWhenClosed = false  // ARC owns it, not AppKit's legacy close-release
        acceptsMouseMovedEvents = true
        collectionBehavior = [
            .canJoinAllSpaces,        // visible on whichever Space is active
            .fullScreenAuxiliary,     // allowed on top of another app's full-screen Space
            .stationary,              // unaffected by Exposé / Mission Control
            .ignoresCycle,            // not part of Cmd-` window cycling
        ]
    }

    // Borderless windows refuse key status by default; we need it for Esc and the cursor.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
