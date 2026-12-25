import Foundation

/// The file `window-sets.json`: versioned, and tolerant on read, so one damaged set never
/// loses the others.
public enum WindowSetCodec {
    public static let fileName = "window-sets.json"
    static let currentVersion = 1

    public enum CodecError: Error, Equatable {
        /// Written by a newer CenterFrame; left alone rather than overwritten.
        case newerVersion(found: Int, supported: Int)
        case unreadable
    }

    private struct File: Encodable {
        var version: Int
        var lastRestored: UUID?
        var sets: [WindowSet]
    }

    /// Decodes a set, skipping what is unusable instead of failing.
    private struct Lenient: Decodable {
        let value: WindowSet?
        init(from decoder: any Decoder) throws { value = try? WindowSet(from: decoder) }
    }

    private struct Raw: Decodable {
        var version: Int?
        var lastRestored: UUID?
        var sets: [Lenient]?
        enum CodingKeys: String, CodingKey { case version, lastRestored, sets }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = try? c.decodeIfPresent(Int.self, forKey: .version)
            lastRestored = try? c.decodeIfPresent(UUID.self, forKey: .lastRestored)
            sets = try? c.decodeIfPresent([Lenient].self, forKey: .sets)
        }
    }

    /// A file as read: its sets and its version. A newer CenterFrame's file is read as far as
    /// possible and must never be overwritten (SPEC §1).
    public struct Reading: Equatable, Sendable {
        public var library: WindowSetLibrary
        public var version: Int
        public var isNewer: Bool { version > WindowSetCodec.currentVersion }
    }

    /// Reads a file of any version; throws `unreadable` only for one that can't be used at all.
    public static func read(_ data: Data) throws -> Reading {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let raw = try? decoder.decode(Raw.self, from: data) else { throw CodecError.unreadable }
        let version = raw.version ?? 1
        guard version >= 1 else { throw CodecError.unreadable }
        return Reading(library: library(from: raw), version: version)
    }

    /// Reads a file this version may also write; a newer one throws `newerVersion`.
    public static func decode(_ data: Data) throws -> WindowSetLibrary {
        let reading = try read(data)
        if reading.isNewer { throw CodecError.newerVersion(found: reading.version, supported: currentVersion) }
        return reading.library
    }

    private static func library(from raw: Raw) -> WindowSetLibrary {
        var seen = Set<UUID>()
        let sets = (raw.sets ?? []).compactMap(\.value).filter { seen.insert($0.id).inserted && !$0.entries.isEmpty }
        var library = WindowSetLibrary()
        for set in sets { library.save(set) }
        library.lastRestoredID = raw.lastRestored.flatMap { library.set(withID: $0) == nil ? nil : $0 }
        return library
    }

    public static func encode(_ library: WindowSetLibrary) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(File(version: currentVersion, lastRestored: library.lastRestoredID, sets: library.sets))
    }
}
