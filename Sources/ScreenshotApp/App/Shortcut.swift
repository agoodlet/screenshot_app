import AppKit
import Carbon.HIToolbox

/// A global shortcut in the form Carbon's RegisterEventHotKey wants:
/// a virtual key code (physical key position) plus Carbon modifier flags.
struct Shortcut: Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
    /// Human-readable form, e.g. "⇧⌘2".
    let display: String

    static let defaultString = "shift+cmd+2"
    static let `default` = Shortcut(keyCode: UInt32(kVK_ANSI_2), modifiers: UInt32(shiftKey | cmdKey), keyName: "2")

    /// Default for the editor-local "close and copy" shortcut: bare Esc.
    static let defaultCloseAndCopyString = "esc"
    static let defaultCloseAndCopy = Shortcut(keyCode: UInt32(kVK_Escape), modifiers: 0, keyName: "esc")

    init(keyCode: UInt32, modifiers: UInt32, keyName: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.display = Shortcut.symbols(for: modifiers) + Shortcut.displayName(for: keyName)
    }

    // MARK: Parsing

    /// Parses strings like "shift+cmd+2", "Ctrl+Option+S", "cmd+shift+f5", "f13".
    /// - Case-insensitive, whitespace around parts is ignored, order doesn't matter.
    /// - Exactly one non-modifier key.
    /// - At least one modifier, unless the key is a function key (a bare "a" would
    ///   hijack normal typing system-wide) or `allowBare` is true. Pass `allowBare: true`
    ///   only for LOCAL shortcuts (matched against our own windows' key events), never
    ///   for a global Carbon hotkey.
    static func parse(_ string: String, allowBare: Bool = false) throws -> Shortcut {
        let parts = string.lowercased()
            .split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        guard !parts.isEmpty, !parts.contains(where: \.isEmpty) else {
            throw ShortcutError.malformed(string)
        }

        var modifiers: UInt32 = 0
        var key: (name: String, code: UInt32)?

        for part in parts {
            if let flag = modifierAliases[part] {
                modifiers |= flag
            } else if let code = keyCodes[part] {
                if key != nil { throw ShortcutError.multipleKeys(string) }
                key = (part, code)
            } else {
                throw ShortcutError.unknownPart(part, in: string)
            }
        }

        guard let key else { throw ShortcutError.noKey(string) }
        let isFunctionKey = key.name.hasPrefix("f") && key.name.count > 1 && key.name.dropFirst().allSatisfy(\.isNumber)
        if modifiers == 0 && !isFunctionKey && !allowBare {
            throw ShortcutError.needsModifier(string)
        }
        return Shortcut(keyCode: key.code, modifiers: modifiers, keyName: key.name)
    }

    // MARK: Tables

    /// Modifier words → Carbon modifier masks (NOT NSEvent.ModifierFlags; different bit values).
    static let modifierAliases: [String: UInt32] = [
        "cmd": UInt32(cmdKey), "command": UInt32(cmdKey), "⌘": UInt32(cmdKey),
        "shift": UInt32(shiftKey), "⇧": UInt32(shiftKey),
        "opt": UInt32(optionKey), "option": UInt32(optionKey), "alt": UInt32(optionKey), "⌥": UInt32(optionKey),
        "ctrl": UInt32(controlKey), "control": UInt32(controlKey), "⌃": UInt32(controlKey),
    ]

    /// Key names → Carbon virtual key codes (kVK_*). These are PHYSICAL positions on an
    /// ANSI (US) keyboard; see the developer guide for what that means on other layouts.
    static let keyCodes: [String: UInt32] = {
        var map: [String: Int] = [
            // Letters
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
            "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
            "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
            "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
            "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y,
            "z": kVK_ANSI_Z,
            // Digits (top row)
            "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
            "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
            // Function keys
            "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6,
            "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10, "f11": kVK_F11, "f12": kVK_F12,
            "f13": kVK_F13, "f14": kVK_F14, "f15": kVK_F15, "f16": kVK_F16, "f17": kVK_F17,
            "f18": kVK_F18, "f19": kVK_F19, "f20": kVK_F20,
            // Named keys
            "space": kVK_Space, "return": kVK_Return, "enter": kVK_Return, "tab": kVK_Tab,
            "escape": kVK_Escape, "esc": kVK_Escape,
            "delete": kVK_Delete, "backspace": kVK_Delete, "forwarddelete": kVK_ForwardDelete,
            "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
            "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
            // Punctuation (by name, because "+" is the separator)
            "minus": kVK_ANSI_Minus, "equal": kVK_ANSI_Equal, "comma": kVK_ANSI_Comma,
            "period": kVK_ANSI_Period, "slash": kVK_ANSI_Slash, "backslash": kVK_ANSI_Backslash,
            "semicolon": kVK_ANSI_Semicolon, "quote": kVK_ANSI_Quote, "grave": kVK_ANSI_Grave,
            "leftbracket": kVK_ANSI_LeftBracket, "rightbracket": kVK_ANSI_RightBracket,
        ]
        map["arrowleft"] = kVK_LeftArrow; map["arrowright"] = kVK_RightArrow
        map["arrowup"] = kVK_UpArrow; map["arrowdown"] = kVK_DownArrow
        return map.mapValues { UInt32($0) }
    }()

    // MARK: Local matching

    /// True if a keyDown NSEvent is exactly this shortcut (same physical key, same
    /// modifiers - extra modifiers mean no match). Used for editor-local shortcuts.
    func matches(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, UInt32(event.keyCode) == keyCode else { return false }
        return Shortcut.carbonModifiers(from: event.modifierFlags) == modifiers
    }

    /// Cocoa modifier flags (NSEvent.ModifierFlags) -> Carbon masks (cmdKey etc.).
    /// Different bit layouts, so map each flag explicitly. Caps Lock, Fn and the
    /// numeric-pad flag are ignored (arrow/F-keys carry .function and .numericPad).
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        let f = flags.intersection(.deviceIndependentFlagsMask)
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        return m
    }

    // MARK: Display

    /// Apple's canonical modifier order: ⌃ ⌥ ⇧ ⌘.
    private static func symbols(for modifiers: UInt32) -> String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s
    }

    private static func displayName(for key: String) -> String {
        let special: [String: String] = [
            "space": "Space", "return": "↩", "enter": "↩", "tab": "⇥", "escape": "⎋", "esc": "⎋",
            "delete": "⌫", "backspace": "⌫", "forwarddelete": "⌦",
            "left": "←", "right": "→", "up": "↑", "down": "↓",
            "arrowleft": "←", "arrowright": "→", "arrowup": "↑", "arrowdown": "↓",
            "home": "↖", "end": "↘", "pageup": "⇞", "pagedown": "⇟",
            "minus": "-", "equal": "=", "comma": ",", "period": ".", "slash": "/", "backslash": "\\",
            "semicolon": ";", "quote": "'", "grave": "`", "leftbracket": "[", "rightbracket": "]",
        ]
        return special[key] ?? key.uppercased()
    }
}

enum ShortcutError: LocalizedError {
    case malformed(String)
    case unknownPart(String, in: String)
    case multipleKeys(String)
    case noKey(String)
    case needsModifier(String)

    var errorDescription: String? {
        switch self {
        case let .malformed(s):
            return "\"\(s)\" isn't a valid shortcut. Use parts joined by \"+\", like \"shift+cmd+2\"."
        case let .unknownPart(part, s):
            return "\"\(part)\" in \"\(s)\" isn't a known key or modifier."
        case let .multipleKeys(s):
            return "\"\(s)\" has more than one non-modifier key. Use exactly one, like \"ctrl+opt+s\"."
        case let .noKey(s):
            return "\"\(s)\" only has modifiers. Add a key, like \"shift+cmd+2\"."
        case let .needsModifier(s):
            return "\"\(s)\" needs at least one modifier (cmd, shift, opt or ctrl). Only F-keys can be used alone."
        }
    }
}
