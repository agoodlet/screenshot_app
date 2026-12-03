import Foundation

/// User settings stored as JSON at
/// ~/Library/Application Support/ScreenshotApp/config.json
///
/// Example:
///     { "closeAndCopy" : "esc", "hotkey" : "shift+cmd+2" }
struct Config: Codable, Equatable {
    /// Global capture shortcut, e.g. "shift+cmd+2", "ctrl+opt+s", "f13". See Shortcut.parse.
    var hotkey: String
    /// Editor-LOCAL shortcut that copies the annotated screenshot and closes all editors.
    /// Bare keys are allowed here (default "esc") because it is never registered globally.
    var closeAndCopy: String

    static let `default` = Config(hotkey: Shortcut.defaultString, closeAndCopy: Shortcut.defaultCloseAndCopyString)

    init(hotkey: String, closeAndCopy: String) {
        self.hotkey = hotkey
        self.closeAndCopy = closeAndCopy
    }

    /// Missing keys fall back to defaults, so older or hand-trimmed files keep working
    /// when new settings are added later.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hotkey = try container.decodeIfPresent(String.self, forKey: .hotkey) ?? Config.default.hotkey
        closeAndCopy = try container.decodeIfPresent(String.self, forKey: .closeAndCopy) ?? Config.default.closeAndCopy
    }

    // MARK: Location

    /// ~/Library/Application Support/ScreenshotApp/
    static var directoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("ScreenshotApp", isDirectory: true)
    }

    static var fileURL: URL { directoryURL.appendingPathComponent("config.json") }

    // MARK: Load / save

    /// Reads the config file. If it doesn't exist yet, creates the directory and writes
    /// the defaults first. A file that exists but can't be decoded throws (and is left
    /// untouched, so the user's edits aren't lost).
    static func load() throws -> Config {
        let fm = FileManager.default
        if !fm.fileExists(atPath: fileURL.path) {
            try Config.default.save()
            return .default
        }
        let data = try Data(contentsOf: fileURL)
        do {
            return try JSONDecoder().decode(Config.self, from: data)
        } catch {
            throw ConfigError.invalidJSON(underlying: error)
        }
    }

    func save() throws {
        try FileManager.default.createDirectory(at: Config.directoryURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(self)
        data.append(0x0A) // trailing newline, friendlier for editors
        try data.write(to: Config.fileURL, options: .atomic)
    }
}

enum ConfigError: LocalizedError {
    case invalidJSON(underlying: Error)

    var errorDescription: String? {
        switch self {
        case let .invalidJSON(underlying):
            return "config.json isn't valid: \(ConfigError.describe(underlying))"
        }
    }

    /// Turns JSONDecoder's verbose DecodingError into one readable line.
    private static func describe(_ error: Error) -> String {
        guard let decodingError = error as? DecodingError else { return error.localizedDescription }
        switch decodingError {
        case let .dataCorrupted(context):
            return (context.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
                ?? context.debugDescription
        case let .typeMismatch(_, context), let .valueNotFound(_, context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return "\(path): \(context.debugDescription)"
        case let .keyNotFound(key, _):
            return "missing key \"\(key.stringValue)\""
        @unknown default:
            return error.localizedDescription
        }
    }
}
