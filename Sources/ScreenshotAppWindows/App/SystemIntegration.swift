import Foundation
import ScreenshotCore
import WinSDK

extension ConfigStore {
    /// %APPDATA%\ScreenshotApp\config.json
    static var windows: ConfigStore {
        let env = ProcessInfo.processInfo.environment
        let appData = env["APPDATA"].flatMap { $0.isEmpty ? nil : $0 }
            ?? ((env["USERPROFILE"] ?? "C:\\Users\\Default") + "\\AppData\\Roaming")
        return ConfigStore(directoryURL: URL(fileURLWithPath: appData, isDirectory: true)
            .appendingPathComponent("ScreenshotApp", isDirectory: true))
    }
}

extension URL {
    /// Backslash path for Win32 APIs and messages.
    var windowsPath: String {
        var p = path
        // Foundation may report "/C:/Users/..." for "C:\Users\...".
        if p.hasPrefix("/"), p.dropFirst().dropFirst().first == ":" { p.removeFirst() }
        return p.replacingOccurrences(of: "/", with: "\\")
    }
}

/// "Launch at Login": a value under HKCU\...\CurrentVersion\Run, the same mechanism
/// as the Startup apps page in Settings, which can also disable it (StartupApproved).
enum LoginItem {
    private static let runKey = "Software\\Microsoft\\Windows\\CurrentVersion\\Run"
    private static let approvedKey = "Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\StartupApproved\\Run"
    private static let valueName = "ScreenshotApp"

    static var executablePath: String {
        var buffer = [WCHAR](repeating: 0, count: 32_768)
        let n = GetModuleFileNameW(nil, &buffer, DWORD(buffer.count))
        return String(decoding: buffer[0..<Int(n)], as: UTF16.self)
    }

    private static var command: String { "\"\(executablePath)\"" }

    static var isEnabled: Bool {
        var size: DWORD = 0
        let exists = RegGetValueW(Win32.hkeyCurrentUser, runKey.wide, valueName.wide, DWORD(RRF_RT_REG_SZ), nil, nil, &size) == ERROR_SUCCESS
        return exists && !isDisabledInSettings
    }

    /// Settings › Apps › Startup writes 0x03 / 0x07 (disabled) or 0x02 / 0x06 (enabled)
    /// as the first byte of a binary value.
    private static var isDisabledInSettings: Bool {
        var data = [UInt8](repeating: 0, count: 12)
        var size = DWORD(data.count)
        let status = RegGetValueW(Win32.hkeyCurrentUser, approvedKey.wide, valueName.wide, DWORD(RRF_RT_REG_BINARY), nil, &data, &size)
        guard status == ERROR_SUCCESS, size > 0 else { return false }
        return data[0] & 0x01 != 0
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            let value = command.wide
            let status = value.withUnsafeBytes { bytes in
                RegSetKeyValueW(Win32.hkeyCurrentUser, runKey.wide, valueName.wide, DWORD(REG_SZ), bytes.baseAddress, DWORD(bytes.count))
            }
            guard status == ERROR_SUCCESS else { throw LoginItemError.registry(DWORD(bitPattern: status)) }
            // Re-enabling from our menu overrides an earlier "disabled" in Settings.
            RegDeleteKeyValueW(Win32.hkeyCurrentUser, approvedKey.wide, valueName.wide)
        } else {
            let status = RegDeleteKeyValueW(Win32.hkeyCurrentUser, runKey.wide, valueName.wide)
            guard status == ERROR_SUCCESS || status == ERROR_FILE_NOT_FOUND else {
                throw LoginItemError.registry(DWORD(bitPattern: status))
            }
            RegDeleteKeyValueW(Win32.hkeyCurrentUser, approvedKey.wide, valueName.wide)
        }
    }
}

enum LoginItemError: LocalizedError {
    case registry(DWORD)

    var errorDescription: String? {
        switch self {
        case let .registry(code):
            return "Couldn't change Launch at Login: \(Win32.describe(code)) (error \(code))."
        }
    }
}

/// The global capture hotkey (RegisterHotKey on the tray window).
final class HotKeyManager {
    static let captureID: Int32 = 1
    /// Esc while a region selection is on screen (registered only during selection).
    static let cancelSelectionID: Int32 = 2

    private(set) var current: Shortcut?
    private let window: () -> HWND?

    init(window: @escaping () -> HWND?) {
        self.window = window
    }

    /// Replaces any previous registration. Returns 0 or a Win32 error code.
    @discardableResult
    func register(_ shortcut: Shortcut) -> DWORD {
        unregister()
        guard let vk = Self.virtualKey(for: shortcut) else { return DWORD(ERROR_INVALID_PARAMETER) }
        let mods = WindowsKeyCode.hotKeyModifiers(shortcut.modifiers) | WindowsKeyCode.modNoRepeat
        guard RegisterHotKey(window(), Self.captureID, mods, vk) else { return Win32.lastError }
        current = shortcut
        return 0
    }

    func unregister() {
        if current != nil { UnregisterHotKey(window(), Self.captureID) }
        current = nil
    }

    /// Virtual-key code for a shortcut's key. Letters, digits and punctuation are
    /// stored by physical position (scan code) and mapped through the current
    /// keyboard layout, like the Mac app's key codes.
    static func virtualKey(for shortcut: Shortcut) -> UINT? {
        let code = shortcut.keyCode
        guard WindowsKeyCode.isScanCode(code) else { return UINT(code) }
        let vk = MapVirtualKeyW(WindowsKeyCode.scanCode(code), UINT(MAPVK_VSC_TO_VK))
        return vk == 0 ? nil : vk
    }

    static func describe(_ error: DWORD) -> String {
        if error == Win32.errorHotkeyAlreadyRegistered {
            return "another app is already using it, error \(error)"
        }
        if error == DWORD(ERROR_INVALID_PARAMETER) {
            return "Windows rejected the key combination, error \(error)"
        }
        return "\(Win32.describe(error)), error \(error)"
    }
}

/// Matching config shortcuts against keyboard messages in our own windows.
enum KeyEvent {
    /// The modifier keys held right now, in the shared Modifiers vocabulary
    /// ("cmd" in config.json is Ctrl on Windows, so only .control is reported).
    static var currentModifiers: Modifiers {
        var m = Modifiers()
        if Win32.isKeyDown(VK_CONTROL) { m.insert(.control) }
        if Win32.isKeyDown(VK_SHIFT) { m.insert(.shift) }
        if Win32.isKeyDown(VK_MENU) { m.insert(.option) }
        if Win32.isKeyDown(VK_LWIN) || Win32.isKeyDown(VK_RWIN) { m.insert(.windowsKey) }
        return m
    }

    /// Does a WM_KEYDOWN / WM_SYSKEYDOWN (`wParam` = VK, `lParam` bits 16-23 = scan
    /// code) press `shortcut` with exactly its modifiers?
    static func matches(_ shortcut: Shortcut, wParam: WPARAM, lParam: LPARAM) -> Bool {
        var wanted = shortcut.modifiers
        if wanted.contains(.command) { wanted.remove(.command); wanted.insert(.control) }
        guard currentModifiers == wanted else { return false }
        let code = shortcut.keyCode
        if WindowsKeyCode.isScanCode(code) {
            let scan = UInt32((lParam >> 16) & 0xFF)
            let extended = (lParam >> 24) & 1 != 0
            return !extended && scan == WindowsKeyCode.scanCode(code)
        }
        return UInt32(truncatingIfNeeded: wParam) == code
    }
}
