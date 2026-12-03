import AppKit
import ScreenshotCore

/// macOS side of the shared Shortcut: `keyCode` is already a Carbon virtual key
/// code (physical key position), so only the modifier bits need translating.
extension Shortcut {
    /// Carbon modifier masks (cmdKey etc.) for RegisterEventHotKey.
    var carbonModifiers: UInt32 { MacKeyCodes.carbonModifiers(modifiers) }

    /// True if a keyDown NSEvent is exactly this shortcut (same physical key, same
    /// modifiers - extra modifiers mean no match). Used for editor-local shortcuts.
    func matches(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, UInt32(event.keyCode) == keyCode else { return false }
        return Modifiers(event.modifierFlags) == modifiers
    }
}

extension Modifiers {
    /// Cocoa modifier flags (NSEvent.ModifierFlags) -> Modifiers. Caps Lock, Fn and the
    /// numeric-pad flag are ignored (arrow/F-keys carry .function and .numericPad).
    init(_ flags: NSEvent.ModifierFlags) {
        self.init(rawValue: 0)
        let f = flags.intersection(.deviceIndependentFlagsMask)
        if f.contains(.command) { insert(.command) }
        if f.contains(.shift) { insert(.shift) }
        if f.contains(.option) { insert(.option) }
        if f.contains(.control) { insert(.control) }
    }
}
