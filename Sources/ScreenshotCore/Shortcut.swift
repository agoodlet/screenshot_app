import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Modifier keys, independent of any platform's bit layout.
public struct Modifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    /// ⌘ on macOS. Never set on Windows, where "cmd" in config.json means Ctrl.
    public static let command = Modifiers(rawValue: 1 << 0)
    public static let shift = Modifiers(rawValue: 1 << 1)
    /// ⌥ on macOS, Alt on Windows.
    public static let option = Modifiers(rawValue: 1 << 2)
    public static let control = Modifiers(rawValue: 1 << 3)
    /// The Windows logo key. Windows only.
    public static let windowsKey = Modifiers(rawValue: 1 << 4)
}

/// A keyboard shortcut parsed from config.json: one key plus modifiers.
///
/// `keyCode` is the platform's own code for the key's PHYSICAL position on a US
/// (ANSI) keyboard. On macOS it is a Carbon virtual key code (`kVK_*`), ready for
/// `RegisterEventHotKey` and `NSEvent.keyCode`. On Windows see `WindowsKeyCode`.
public struct Shortcut: Equatable {
    public let platform: Platform
    public let keyCode: UInt32
    public let modifiers: Modifiers
    /// The key part as written in config.json (lower-cased), e.g. "2", "esc".
    public let keyName: String

    public init(platform: Platform, keyCode: UInt32, modifiers: Modifiers, keyName: String) {
        self.platform = platform
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyName = keyName
    }

    /// Two shortcuts are the same if they press the same key with the same modifiers,
    /// whichever alias was used to write them ("esc" == "escape").
    public static func == (a: Shortcut, b: Shortcut) -> Bool {
        a.platform == b.platform && a.keyCode == b.keyCode && a.modifiers == b.modifiers
    }

    /// Human-readable form: "⇧⌘2" on macOS, "Ctrl+Shift+2" on Windows.
    public var display: String {
        switch platform {
        case .macOS:
            return Shortcut.macSymbols(for: modifiers) + Shortcut.macDisplayName(for: keyName)
        case .windows:
            return (Shortcut.windowsModifierNames(for: modifiers) + [Shortcut.windowsDisplayName(for: keyName)]).joined(separator: "+")
        }
    }

    // MARK: Defaults

    /// Default global capture hotkey as written in config.json.
    public static func defaultHotkeyString(for platform: Platform) -> String {
        platform == .windows ? "shift+ctrl+2" : "shift+cmd+2"
    }

    /// Default for the editor-local "close and copy" shortcut: bare Esc.
    public static let defaultCloseAndCopyString = "esc"

    public static func defaultHotkey(for platform: Platform) -> Shortcut {
        // The default strings are covered by tests, so parsing them can't fail.
        try! parse(defaultHotkeyString(for: platform), platform: platform)
    }

    public static func defaultCloseAndCopy(for platform: Platform) -> Shortcut {
        try! parse(defaultCloseAndCopyString, allowBare: true, platform: platform)
    }

    // MARK: Parsing

    /// Parses strings like "shift+cmd+2", "Ctrl+Option+S", "cmd+shift+f5", "f13".
    /// - Case-insensitive, whitespace around parts is ignored, order doesn't matter.
    /// - Exactly one non-modifier key.
    /// - At least one modifier, unless the key is a function key (a bare "a" would
    ///   hijack normal typing system-wide) or `allowBare` is true. Pass `allowBare: true`
    ///   only for LOCAL shortcuts (matched against our own windows' key events), never
    ///   for a global hotkey.
    public static func parse(_ string: String, allowBare: Bool = false, platform: Platform = .current) throws -> Shortcut {
        let parts = string.lowercased()
            .split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        guard !parts.isEmpty, !parts.contains(where: \.isEmpty) else {
            throw ShortcutError.malformed(string, platform: platform)
        }

        let modifierTable = modifierAliases(for: platform)
        let keyTable = keyCodes(for: platform)
        var modifiers: Modifiers = []
        var key: (name: String, code: UInt32)?

        for part in parts {
            if let flag = modifierTable[part] {
                modifiers.formUnion(flag)
            } else if let code = keyTable[part] {
                if key != nil { throw ShortcutError.multipleKeys(string, platform: platform) }
                key = (part, code)
            } else {
                throw ShortcutError.unknownPart(part, in: string, platform: platform)
            }
        }

        guard let key else { throw ShortcutError.noKey(string, platform: platform) }
        let isFunctionKey = key.name.hasPrefix("f") && key.name.count > 1 && key.name.dropFirst().allSatisfy(\.isNumber)
        if modifiers.isEmpty && !isFunctionKey && !allowBare {
            throw ShortcutError.needsModifier(string, platform: platform)
        }
        return Shortcut(platform: platform, keyCode: key.code, modifiers: modifiers, keyName: key.name)
    }

    // MARK: Tables

    /// Modifier words → modifiers. On Windows, "cmd"/"command" mean Ctrl so a config
    /// written on a Mac still does the natural thing.
    public static func modifierAliases(for platform: Platform) -> [String: Modifiers] {
        switch platform {
        case .macOS:
            return [
                "cmd": .command, "command": .command, "⌘": .command,
                "shift": .shift, "⇧": .shift,
                "opt": .option, "option": .option, "alt": .option, "⌥": .option,
                "ctrl": .control, "control": .control, "⌃": .control,
            ]
        case .windows:
            return [
                "ctrl": .control, "control": .control, "cmd": .control, "command": .control,
                "shift": .shift,
                "alt": .option, "opt": .option, "option": .option,
                "win": .windowsKey, "windows": .windowsKey, "super": .windowsKey,
            ]
        }
    }

    public static func keyCodes(for platform: Platform) -> [String: UInt32] {
        switch platform {
        case .macOS: return MacKeyCodes.table
        case .windows: return WindowsKeyCode.table
        }
    }

    // MARK: Display

    /// Apple's canonical modifier order: ⌃ ⌥ ⇧ ⌘.
    private static func macSymbols(for modifiers: Modifiers) -> String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s
    }

    private static func macDisplayName(for key: String) -> String {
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

    /// Windows' usual order: Win, Ctrl, Alt, Shift.
    private static func windowsModifierNames(for modifiers: Modifiers) -> [String] {
        var names: [String] = []
        if modifiers.contains(.windowsKey) { names.append("Win") }
        if modifiers.contains(.control) || modifiers.contains(.command) { names.append("Ctrl") }
        if modifiers.contains(.option) { names.append("Alt") }
        if modifiers.contains(.shift) { names.append("Shift") }
        return names
    }

    private static func windowsDisplayName(for key: String) -> String {
        let special: [String: String] = [
            "space": "Space", "return": "Enter", "enter": "Enter", "tab": "Tab", "escape": "Esc", "esc": "Esc",
            "delete": "Del", "backspace": "Backspace", "forwarddelete": "Del",
            "left": "Left", "right": "Right", "up": "Up", "down": "Down",
            "arrowleft": "Left", "arrowright": "Right", "arrowup": "Up", "arrowdown": "Down",
            "home": "Home", "end": "End", "pageup": "PgUp", "pagedown": "PgDn",
            "minus": "-", "equal": "=", "comma": ",", "period": ".", "slash": "/", "backslash": "\\",
            "semicolon": ";", "quote": "'", "grave": "`", "leftbracket": "[", "rightbracket": "]",
        ]
        return special[key] ?? key.uppercased()
    }
}

public enum ShortcutError: LocalizedError, Equatable {
    case malformed(String, platform: Platform)
    case unknownPart(String, in: String, platform: Platform)
    case multipleKeys(String, platform: Platform)
    case noKey(String, platform: Platform)
    case needsModifier(String, platform: Platform)

    public var errorDescription: String? {
        switch self {
        case let .malformed(s, platform):
            return "\"\(s)\" isn't a valid shortcut. Use parts joined by \"+\", like \"\(Shortcut.defaultHotkeyString(for: platform))\"."
        case let .unknownPart(part, s, _):
            return "\"\(part)\" in \"\(s)\" isn't a known key or modifier."
        case let .multipleKeys(s, platform):
            let example = platform == .windows ? "ctrl+alt+s" : "ctrl+opt+s"
            return "\"\(s)\" has more than one non-modifier key. Use exactly one, like \"\(example)\"."
        case let .noKey(s, platform):
            return "\"\(s)\" only has modifiers. Add a key, like \"\(Shortcut.defaultHotkeyString(for: platform))\"."
        case let .needsModifier(s, platform):
            let list = platform == .windows ? "ctrl, shift, alt or win" : "cmd, shift, opt or ctrl"
            return "\"\(s)\" needs at least one modifier (\(list)). Only F-keys can be used alone."
        }
    }
}
