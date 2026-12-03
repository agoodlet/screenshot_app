import Foundation
import ScreenshotCore

extension ConfigStore {
    /// ~/Library/Application Support/ScreenshotApp/config.json
    static var macOS: ConfigStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return ConfigStore(directoryURL: base.appendingPathComponent("ScreenshotApp", isDirectory: true))
    }
}
