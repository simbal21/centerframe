import Foundation

public enum ConfigError: Error, Equatable, CustomStringConvertible {
    case newerSchema(found: Int, supported: Int)
    case invalid(String)

    public var description: String {
        switch self {
        case let .newerSchema(found, supported):
            return "The configuration was written by a newer CenterFrame (schema \(found), this version supports \(supported))."
        case let .invalid(reason):
            return "The configuration file is not valid: \(reason)"
        }
    }
}

/// Why `config.json` could not be read, in the terms the warning uses (SPEC §1).
public enum ConfigReadFailure: Equatable, Sendable {
    /// A newer CenterFrame wrote it: used as far as understood, never written over.
    case newer
    /// Valid JSON, but a kept setting has a wrong or missing value.
    case wrongValue
    case notJSON
    /// Not opened at all (permissions, a folder in its place, ...).
    case cannotOpen

    /// `fileData`: the file read again, to tell broken JSON from a wrong value.
    public static func classify(_ error: Error, fileData: Data?) -> ConfigReadFailure {
        switch error as? ConfigError {
        case .newerSchema?: return .newer
        case .invalid?:
            let isJSON = fileData.flatMap { try? JSONSerialization.jsonObject(with: $0) } != nil
            return isJSON ? .wrongValue : .notJSON
        case nil: return .cannotOpen
        }
    }
}

/// Reads and writes `config.json`.
///
/// Older files are read tolerantly: keys of removed settings are ignored, never an error. A kept
/// key with a wrong value is an error, and callers must then never overwrite the user's file:
/// keep running on defaults, show the error, and only write after moving the broken file to
/// `brokenFileName`.
public enum ConfigCodec {
    public static let fileName = "config.json"
    public static let brokenFileName = "config.broken.json"

    /// A file as read: its settings, and whether a newer CenterFrame wrote it.
    public struct Reading: Equatable, Sendable {
        public var config: Config
        /// Set for a file of a newer schema: it was read as far as possible (unknown keys are
        /// ignored as always) and must never be overwritten (SPEC §1).
        public var newerSchema: ConfigError?

        public init(config: Config, newerSchema: ConfigError? = nil) {
            self.config = config
            self.newerSchema = newerSchema
        }
    }

    /// Reads a file of any schema version. Throws only for a file that can't be used at all
    /// (not JSON, or a kept setting with a wrong value).
    public static func read(_ data: Data) throws -> Reading {
        var config: Config
        do {
            config = try JSONDecoder().decode(Config.self, from: data)
        } catch let error as DecodingError {
            throw ConfigError.invalid(describe(error))
        }
        guard config.schemaVersion >= 1 else {
            throw ConfigError.invalid("schemaVersion must be 1 or higher")
        }
        guard config.schemaVersion <= Config.currentSchemaVersion else {
            return Reading(config: config, newerSchema: .newerSchema(found: config.schemaVersion, supported: Config.currentSchemaVersion))
        }
        // A file that already says whether the MacBook has a frame keeps that choice, whatever
        // its schema version says (a file written by a menu toggle without a full save).
        let storesBuiltInFrame = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["builtInFrame"] != nil
        migrate(&config, keepBuiltInFrame: storesBuiltInFrame)
        return Reading(config: config)
    }

    /// Reads a file this version may also write; a newer one throws `newerSchema`.
    public static func decode(_ data: Data) throws -> Config {
        let reading = try read(data)
        if let newer = reading.newerSchema { throw newer }
        return reading.config
    }

    /// Writes only the kept settings, always with the current schema version.
    public static func encode(_ config: Config) throws -> Data {
        var current = config
        current.schemaVersion = Config.currentSchemaVersion
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(current)
    }

    /// Upgrades older schema versions in place.
    static func migrate(_ config: inout Config, keepBuiltInFrame: Bool) {
        // 7 → 8: the built-in display is managed only after the user switches it on
        //        (`builtInEnabled`, false in older files): an old enabled profile stays off.
        // 8 → 9: the MacBook may run without a frame (`builtInFrame`). A MacBook someone switched
        //        on before had a frame; it keeps it.
        if config.schemaVersion < 9, !keepBuiltInFrame { config.builtInFrame = config.builtInEnabled }
        // 9 → 10: settings of removed features are dropped (their keys are simply not read).
        config.schemaVersion = Config.currentSchemaVersion
    }

    private static func describe(_ error: DecodingError) -> String {
        func path(_ context: DecodingError.Context) -> String {
            let p = context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
            return p.isEmpty ? "top level" : p
        }
        switch error {
        case let .typeMismatch(_, ctx), let .valueNotFound(_, ctx), let .dataCorrupted(ctx):
            return "\(path(ctx)): \(ctx.debugDescription)"
        case let .keyNotFound(key, ctx):
            return "\(path(ctx)): missing \(key.stringValue)"
        @unknown default:
            return String(describing: error)
        }
    }
}
