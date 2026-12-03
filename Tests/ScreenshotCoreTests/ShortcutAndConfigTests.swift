#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
import ScreenshotCore

final class ShortcutTests: XCTestCase {
    func testMacDefaults() throws {
        let hotkey = Shortcut.defaultHotkey(for: .macOS)
        XCTAssertEqual(hotkey.display, "⇧⌘2")
        XCTAssertEqual(hotkey.keyCode, 0x13)
        XCTAssertEqual(MacKeyCodes.carbonModifiers(hotkey.modifiers), MacKeyCodes.shiftMask | MacKeyCodes.commandMask)
        XCTAssertEqual(Shortcut.defaultCloseAndCopy(for: .macOS).display, "⎋")
        XCTAssertEqual(Config.defaults(for: .macOS), Config(hotkey: "shift+cmd+2", closeAndCopy: "esc"))
    }

    func testWindowsDefaults() throws {
        let hotkey = Shortcut.defaultHotkey(for: .windows)
        XCTAssertEqual(hotkey.display, "Ctrl+Shift+2")
        XCTAssertTrue(WindowsKeyCode.isScanCode(hotkey.keyCode))
        XCTAssertEqual(WindowsKeyCode.scanCode(hotkey.keyCode), 0x03)
        XCTAssertEqual(WindowsKeyCode.hotKeyModifiers(hotkey.modifiers), WindowsKeyCode.modShift | WindowsKeyCode.modControl)
        let esc = Shortcut.defaultCloseAndCopy(for: .windows)
        XCTAssertEqual(esc.display, "Esc")
        XCTAssertEqual(esc.keyCode, 0x1B)
        XCTAssertEqual(Config.defaults(for: .windows), Config(hotkey: "shift+ctrl+2", closeAndCopy: "esc"))
    }

    func testParsingIsCaseAndOrderInsensitive() throws {
        for platform in [Platform.macOS, .windows] {
            let a = try Shortcut.parse(" Ctrl + Alt+S ", platform: platform)
            let b = try Shortcut.parse("alt+ctrl+s", platform: platform)
            XCTAssertEqual(a, b)
            XCTAssertEqual(a.modifiers, [.control, .option])
        }
    }

    func testAliasesCompareEqual() throws {
        XCTAssertEqual(try Shortcut.parse("esc", allowBare: true, platform: .macOS), try Shortcut.parse("escape", allowBare: true, platform: .macOS))
        XCTAssertEqual(try Shortcut.parse("cmd+left", platform: .macOS), try Shortcut.parse("command+arrowleft", platform: .macOS))
    }

    func testCmdMeansCtrlOnWindows() throws {
        let s = try Shortcut.parse("shift+cmd+2", platform: .windows)
        XCTAssertEqual(s, Shortcut.defaultHotkey(for: .windows))
        XCTAssertEqual(s.display, "Ctrl+Shift+2")
        XCTAssertEqual(try Shortcut.parse("win+shift+s", platform: .windows).display, "Win+Shift+S")
        XCTAssertThrowsError(try Shortcut.parse("win+s", platform: .macOS))
    }

    func testWindowsNamedKeys() throws {
        XCTAssertEqual(try Shortcut.parse("ctrl+delete", platform: .windows).keyCode, 0x2E)
        XCTAssertEqual(try Shortcut.parse("ctrl+backspace", platform: .windows).keyCode, 0x08)
        XCTAssertEqual(try Shortcut.parse("f13", platform: .windows).keyCode, 0x7C)
        XCTAssertEqual(try Shortcut.parse("f20", platform: .windows).keyCode, 0x83)
        XCTAssertEqual(try Shortcut.parse("alt+pageup", platform: .windows).display, "Alt+PgUp")
    }

    func testErrors() {
        XCTAssertThrowsError(try Shortcut.parse("", platform: .macOS)) {
            XCTAssertEqual($0 as? ShortcutError, .malformed("", platform: .macOS))
        }
        XCTAssertThrowsError(try Shortcut.parse("cmd++2", platform: .macOS))
        XCTAssertThrowsError(try Shortcut.parse("cmd+hyper+2", platform: .macOS)) {
            XCTAssertEqual($0.localizedDescription, "\"hyper\" in \"cmd+hyper+2\" isn't a known key or modifier.")
        }
        XCTAssertThrowsError(try Shortcut.parse("cmd+a+b", platform: .macOS)) {
            XCTAssertEqual($0.localizedDescription, "\"cmd+a+b\" has more than one non-modifier key. Use exactly one, like \"ctrl+opt+s\".")
        }
        XCTAssertThrowsError(try Shortcut.parse("cmd+shift", platform: .macOS)) {
            XCTAssertEqual($0.localizedDescription, "\"cmd+shift\" only has modifiers. Add a key, like \"shift+cmd+2\".")
        }
        XCTAssertThrowsError(try Shortcut.parse("a", platform: .macOS)) {
            XCTAssertEqual($0.localizedDescription, "\"a\" needs at least one modifier (cmd, shift, opt or ctrl). Only F-keys can be used alone.")
        }
        XCTAssertThrowsError(try Shortcut.parse("a", platform: .windows)) {
            XCTAssertEqual($0.localizedDescription, "\"a\" needs at least one modifier (ctrl, shift, alt or win). Only F-keys can be used alone.")
        }
        XCTAssertNoThrow(try Shortcut.parse("f13", platform: .macOS))
        XCTAssertNoThrow(try Shortcut.parse("q", allowBare: true, platform: .windows))
    }

    func testBothPlatformsKnowTheSameKeyNames() {
        XCTAssertEqual(Set(MacKeyCodes.table.keys), Set(WindowsKeyCode.table.keys))
    }

    func testMacDisplay() throws {
        XCTAssertEqual(try Shortcut.parse("ctrl+opt+shift+cmd+space", platform: .macOS).display, "⌃⌥⇧⌘Space")
        XCTAssertEqual(try Shortcut.parse("cmd+backslash", platform: .macOS).display, "⌘\\")
        XCTAssertEqual(try Shortcut.parse("f5", platform: .macOS).display, "F5")
    }
}

final class ConfigTests: XCTestCase {
    func testMissingKeysFallBackToDefaults() throws {
        let config = try Config.decode(Data(#"{ "hotkey": "f13" }"#.utf8))
        XCTAssertEqual(config.hotkey, "f13")
        XCTAssertEqual(config.closeAndCopy, "esc")
        XCTAssertEqual(try Config.decode(Data("{}".utf8)), Config.default)
    }

    func testInvalidJSONHasReadableError() {
        XCTAssertThrowsError(try Config.decode(Data(#"{ "hotkey": 5 }"#.utf8))) { error in
            XCTAssertTrue(error.localizedDescription.hasPrefix("config.json isn't valid: hotkey"), error.localizedDescription)
        }
        XCTAssertThrowsError(try Config.decode(Data("{ nope".utf8))) { error in
            XCTAssertTrue(error.localizedDescription.hasPrefix("config.json isn't valid:"), error.localizedDescription)
        }
    }

    func testEncodingFormat() throws {
        let text = String(decoding: try Config(hotkey: "shift+cmd+2", closeAndCopy: "esc").encoded(), as: UTF8.self)
        XCTAssertEqual(text, "{\n  \"closeAndCopy\" : \"esc\",\n  \"hotkey\" : \"shift+cmd+2\"\n}\n")
    }

    func testStoreCreatesDefaultsAndKeepsBadFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ScreenshotCoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ConfigStore(directoryURL: dir)
        XCTAssertFalse(store.fileExists)
        XCTAssertEqual(try store.load(), .default)
        XCTAssertTrue(store.fileExists)

        try Data("not json".utf8).write(to: store.fileURL)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: store.fileURL), Data("not json".utf8), "a broken file is left untouched")
    }

    func testDefaultFileName() {
        let date = Date(timeIntervalSince1970: 1_796_114_530) // 2026-12-01 08:42:10 UTC
        XCTAssertEqual(ExportNaming.defaultFileName(date: date, timeZone: TimeZone(identifier: "UTC")!),
                       "Screenshot 2026-12-01 at 08.42.10.png")
    }
}

final class LayoutTests: XCTestCase {
    func testFitScaleNeverExceedsNaturalSize() {
        let s = EditorLayout.fitScale(container: CGSize(width: 4000, height: 4000), pixelSize: CGSize(width: 200, height: 100), scale: 2)
        XCTAssertEqual(s, 0.5)
        let small = EditorLayout.fitScale(container: CGSize(width: 232, height: 1000), pixelSize: CGSize(width: 400, height: 100), scale: 1)
        XCTAssertEqual(small, 0.5)
    }

    func testInitialContentSize() {
        let size = EditorLayout.initialContentSize(pointSize: CGSize(width: 100, height: 100), visible: CGSize(width: 2000, height: 1000))
        XCTAssertEqual(size, CGSize(width: 760, height: 420))
        let big = EditorLayout.initialContentSize(pointSize: CGSize(width: 5000, height: 5000), visible: CGSize(width: 2000, height: 1000))
        XCTAssertEqual(big, CGSize(width: 1800, height: 900))
    }

    func testRegionSelection() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        XCTAssertEqual(RegionSelection.rect(from: CGPoint(x: 50, y: 60), to: CGPoint(x: 10, y: 20)), CGRect(x: 10, y: 20, width: 40, height: 40))
        XCTAssertEqual(RegionSelection.clamp(CGPoint(x: -5, y: 900), to: screen), CGPoint(x: 0, y: 800))
        XCTAssertEqual(RegionSelection.resolve(CGRect(x: 5, y: 5, width: 3, height: 100), screenBounds: screen), screen)
        XCTAssertEqual(RegionSelection.sizeLabel(for: CGRect(x: 0, y: 0, width: 100.2, height: 50), scale: 2), "200 × 100")
        XCTAssertEqual(RegionSelection.snapToPixels(CGRect(x: 0.3, y: 0.8, width: 10.2, height: 5), scale: 2), CGRect(x: 0, y: 0.5, width: 10, height: 5))
    }
}
