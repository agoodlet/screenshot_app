/// Key names → Carbon virtual key codes (`kVK_*` from HIToolbox/Events.h). These are
/// PHYSICAL positions on an ANSI (US) keyboard. Kept as plain numbers so the core
/// builds without Carbon; a macOS-only unit test checks every entry against Carbon.
public enum MacKeyCodes {
    public static let table: [String: UInt32] = {
        var map: [String: UInt32] = [
            // Letters
            "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07,
            "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10,
            "t": 0x11, "o": 0x1F, "u": 0x20, "i": 0x22, "p": 0x23, "l": 0x25, "j": 0x26, "k": 0x28,
            "n": 0x2D, "m": 0x2E,
            // Digits (top row)
            "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "9": 0x19, "7": 0x1A,
            "8": 0x1C, "0": 0x1D,
            // Function keys
            "f1": 0x7A, "f2": 0x78, "f3": 0x63, "f4": 0x76, "f5": 0x60, "f6": 0x61, "f7": 0x62,
            "f8": 0x64, "f9": 0x65, "f10": 0x6D, "f11": 0x67, "f12": 0x6F, "f13": 0x69, "f14": 0x6B,
            "f15": 0x71, "f16": 0x6A, "f17": 0x40, "f18": 0x4F, "f19": 0x50, "f20": 0x5A,
            // Named keys
            "space": 0x31, "return": 0x24, "enter": 0x24, "tab": 0x30,
            "escape": 0x35, "esc": 0x35,
            "delete": 0x33, "backspace": 0x33, "forwarddelete": 0x75,
            "left": 0x7B, "right": 0x7C, "up": 0x7E, "down": 0x7D,
            "home": 0x73, "end": 0x77, "pageup": 0x74, "pagedown": 0x79,
            // Punctuation (by name, because "+" is the separator)
            "minus": 0x1B, "equal": 0x18, "comma": 0x2B,
            "period": 0x2F, "slash": 0x2C, "backslash": 0x2A,
            "semicolon": 0x29, "quote": 0x27, "grave": 0x32,
            "leftbracket": 0x21, "rightbracket": 0x1E,
        ]
        map["arrowleft"] = map["left"]; map["arrowright"] = map["right"]
        map["arrowup"] = map["up"]; map["arrowdown"] = map["down"]
        return map
    }()

    /// Carbon modifier masks (`cmdKey`, `shiftKey`, … from Events.h). Not the same
    /// bits as `NSEvent.ModifierFlags`.
    public static let commandMask: UInt32 = 1 << 8
    public static let shiftMask: UInt32 = 1 << 9
    public static let optionMask: UInt32 = 1 << 11
    public static let controlMask: UInt32 = 1 << 12

    public static func carbonModifiers(_ modifiers: Modifiers) -> UInt32 {
        var m: UInt32 = 0
        if modifiers.contains(.command) { m |= commandMask }
        if modifiers.contains(.shift) { m |= shiftMask }
        if modifiers.contains(.option) { m |= optionMask }
        if modifiers.contains(.control) { m |= controlMask }
        return m
    }
}

/// Windows key codes for `Shortcut.keyCode`.
///
/// Keys whose meaning depends on the keyboard layout (letters, digits, punctuation)
/// are stored as a PC/AT scan code (set 1) tagged with `scanCodeFlag`, so they name a
/// physical position on a US keyboard just like on macOS. The Windows app turns those
/// into the current layout's virtual-key code (`MapVirtualKeyW`) when registering a
/// hotkey, and compares scan codes when matching key presses. Layout-independent keys
/// (Esc, F-keys, arrows, …) are stored as their `VK_*` virtual-key code.
///
/// Naming follows Windows keycaps: "delete" is the Del key, "backspace" is Backspace.
public enum WindowsKeyCode {
    public static let scanCodeFlag: UInt32 = 0x1_0000

    public static func isScanCode(_ code: UInt32) -> Bool { code & scanCodeFlag != 0 }
    public static func scanCode(_ code: UInt32) -> UInt32 { code & 0xFF }

    /// Modifier flags for `RegisterHotKey` (`MOD_ALT`, `MOD_CONTROL`, `MOD_SHIFT`, `MOD_WIN`).
    public static let modAlt: UInt32 = 0x0001
    public static let modControl: UInt32 = 0x0002
    public static let modShift: UInt32 = 0x0004
    public static let modWin: UInt32 = 0x0008
    public static let modNoRepeat: UInt32 = 0x4000

    public static func hotKeyModifiers(_ modifiers: Modifiers) -> UInt32 {
        var m: UInt32 = 0
        if modifiers.contains(.option) { m |= modAlt }
        if modifiers.contains(.control) || modifiers.contains(.command) { m |= modControl }
        if modifiers.contains(.shift) { m |= modShift }
        if modifiers.contains(.windowsKey) { m |= modWin }
        return m
    }

    public static let table: [String: UInt32] = {
        func sc(_ code: UInt32) -> UInt32 { scanCodeFlag | code }
        var map: [String: UInt32] = [
            // Letters (scan codes)
            "q": sc(0x10), "w": sc(0x11), "e": sc(0x12), "r": sc(0x13), "t": sc(0x14),
            "y": sc(0x15), "u": sc(0x16), "i": sc(0x17), "o": sc(0x18), "p": sc(0x19),
            "a": sc(0x1E), "s": sc(0x1F), "d": sc(0x20), "f": sc(0x21), "g": sc(0x22),
            "h": sc(0x23), "j": sc(0x24), "k": sc(0x25), "l": sc(0x26),
            "z": sc(0x2C), "x": sc(0x2D), "c": sc(0x2E), "v": sc(0x2F), "b": sc(0x30),
            "n": sc(0x31), "m": sc(0x32),
            // Digits (top row, scan codes)
            "1": sc(0x02), "2": sc(0x03), "3": sc(0x04), "4": sc(0x05), "5": sc(0x06),
            "6": sc(0x07), "7": sc(0x08), "8": sc(0x09), "9": sc(0x0A), "0": sc(0x0B),
            // Punctuation (scan codes)
            "minus": sc(0x0C), "equal": sc(0x0D), "leftbracket": sc(0x1A), "rightbracket": sc(0x1B),
            "semicolon": sc(0x27), "quote": sc(0x28), "grave": sc(0x29), "backslash": sc(0x2B),
            "comma": sc(0x33), "period": sc(0x34), "slash": sc(0x35),
            // Named keys (virtual-key codes)
            "space": 0x20, "return": 0x0D, "enter": 0x0D, "tab": 0x09,
            "escape": 0x1B, "esc": 0x1B,
            "backspace": 0x08, "delete": 0x2E, "forwarddelete": 0x2E,
            "left": 0x25, "up": 0x26, "right": 0x27, "down": 0x28,
            "home": 0x24, "end": 0x23, "pageup": 0x21, "pagedown": 0x22,
        ]
        for n in 1...20 { map["f\(n)"] = 0x70 + UInt32(n - 1) } // VK_F1 = 0x70 … VK_F20 = 0x83
        map["arrowleft"] = map["left"]; map["arrowright"] = map["right"]
        map["arrowup"] = map["up"]; map["arrowdown"] = map["down"]
        return map
    }()
}
