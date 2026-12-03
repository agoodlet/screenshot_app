import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// User settings stored as JSON:
/// - macOS: ~/Library/Application Support/ScreenshotApp/config.json
/// - Windows: %APPDATA%\ScreenshotApp\config.json
///
/// Example (macOS):
///     { "closeAndCopy" : "esc", "hotkey" : "shift+cmd+2" }
public struct Config: Codable, Equatable {
    /// Global capture shortcut, e.g. "shift+cmd+2", "ctrl+opt+s", "f13". See Shortcut.parse.
    public var hotkey: String
    /// Editor-LOCAL shortcut that copies the annotated screenshot and closes all editors.
    /// Bare keys are allowed here (default "esc") because it is never registered globally.
    public var closeAndCopy: String

    /// Defaults for the platform this binary runs on.
    public static var `default`: Config { defaults(for: .current) }

    public static func defaults(for platform: Platform) -> Config {
        Config(hotkey: Shortcut.defaultHotkeyString(for: platform), closeAndCopy: Shortcut.defaultCloseAndCopyString)
    }

    public init(hotkey: String, closeAndCopy: String) {
        self.hotkey = hotkey
        self.closeAndCopy = closeAndCopy
    }

    /// Missing keys fall back to defaults, so older or hand-trimmed files keep working
    /// when new settings are added later.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hotkey = try container.decodeIfPresent(String.self, forKey: .hotkey) ?? Config.default.hotkey
        closeAndCopy = try container.decodeIfPresent(String.self, forKey: .closeAndCopy) ?? Config.default.closeAndCopy
    }

    /// Pretty-printed, sorted keys, trailing newline (friendlier for editors).
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(self)
        data.append(0x0A)
        return data
    }

    public static func decode(_ data: Data) throws -> Config {
        do {
            return try JSONDecoder().decode(Config.self, from: data)
        } catch {
            throw ConfigError.invalidJSON(underlying: error)
        }
    }
}

/// Reads and writes config.json in one directory. Each platform supplies its own
/// directory (Application Support on macOS, %APPDATA% on Windows).
public struct ConfigStore {
    public let directoryURL: URL

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    public var fileURL: URL { directoryURL.appendingPathComponent("config.json") }

    public var fileExists: Bool { FileManager.default.fileExists(atPath: fileURL.path) }

    /// Reads the config file. If it doesn't exist yet, creates the directory and writes
    /// the defaults first. A file that exists but can't be decoded throws (and is left
    /// untouched, so the user's edits aren't lost).
    public func load() throws -> Config {
        if !fileExists {
            try save(.default)
            return .default
        }
        let data = try Data(contentsOf: fileURL)
        return try Config.decode(data)
    }

    public func save(_ config: Config) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        try config.encoded().write(to: fileURL, options: .atomic)
    }
}

public enum ConfigError: LocalizedError {
    case invalidJSON(underlying: Error)

    public var errorDescription: String? {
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
