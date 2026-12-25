import Foundation
import CenterFrameCore

/// Why the settings file can't be read: a short reason in plain words for the warning, and the
/// decoder's detail for whoever fixes the file by hand (SPEC §1).
struct ConfigProblem: Equatable {
    /// Completes "The settings file can't be read: …".
    let reason: String
    /// The decoder's own words, for whoever fixes the file by hand (shown collapsed).
    let detail: String
    /// The same in one readable line ("Unexpected character '}' around line 14, column 3."), when
    /// the error says that much.
    var plainDetail: String?
    /// The file, for "Show in Finder".
    var file: URL?

    init(reason: String, detail: String) {
        self.reason = reason
        self.detail = detail
    }

    /// A newer CenterFrame wrote the file: it is used as far as this version understands it,
    /// and nothing is saved over it.
    var isNewer = false

    /// `file`: read again to tell broken JSON from a wrong value.
    init(_ error: Error, file: URL) {
        detail = String(describing: error)
        plainDetail = Self.plain(error)
        self.file = file
        switch ConfigReadFailure.classify(error, fileData: try? Data(contentsOf: file)) {
        case .newer:
            reason = "it was saved by a newer version of CenterFrame"
            isNewer = true
        case .wrongValue: reason = "a setting in it has a wrong or missing value"
        case .notJSON: reason = "it is not valid JSON"
        case .cannotOpen: reason = "it can't be opened"
        }
    }

    /// The warning in the Settings window and the reset alert.
    var message: String {
        isNewer ? "The settings file was saved by a newer version of CenterFrame. Its settings are used as far as this version knows them, and changes are not saved over it."
            : "The settings file can't be read: \(reason). Fix it or reset it."
    }

    /// One readable line from a decoding error: the parser's own sentence for broken JSON, the
    /// setting's name for a wrong or missing value.
    static func plain(_ error: Error) -> String? {
        func path(_ context: DecodingError.Context, _ key: CodingKey? = nil) -> String {
            (context.codingPath + (key.map { [$0] } ?? [])).map(\.stringValue).joined(separator: ".")
        }
        func underlying(_ error: Error?) -> String? {
            (error as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
        }
        switch error as? DecodingError {
        case let .dataCorrupted(context)?:
            return underlying(context.underlyingError) ?? (context.codingPath.isEmpty ? context.debugDescription
                : "“\(path(context))”: \(context.debugDescription)")
        case let .keyNotFound(key, context)?:
            return "“\(path(context, key))” is missing."
        case let .typeMismatch(_, context)?, let .valueNotFound(_, context)?:
            return "“\(path(context))” has a wrong value."
        default:
            return underlying(error)
        }
    }
}

/// Loads and saves `config.json` in `~/Library/Application Support/CenterFrame`.
/// It remembers the file's modification date, so a hand edit made while the app runs is
/// noticed instead of being overwritten. Only used from the main actor (by `AppModel`).
final class ConfigStore {
    enum SaveOutcome {
        case saved
        /// The file was changed on disk since it was last read. Nothing was written; this is
        /// the new content.
        case reloaded(ConfigCodec.Reading)
        /// The file was changed on disk and can't be read. Nothing was written.
        case unreadable(Error)
    }

    let directory: URL
    private var knownDate: Date?

    init(directory: URL) {
        self.directory = directory
    }

    static func standard() -> ConfigStore {
        // Developer aid: tests can point a debug build at another folder. Not a release build:
        // `launchctl setenv` would move every file anywhere, a protected folder would ask for
        // access on the main thread (fact 98).
        #if DEBUG
        if let custom = ProcessInfo.processInfo.environment["CF_CONFIG_DIR"], !custom.isEmpty {
            return ConfigStore(directory: URL(fileURLWithPath: custom, isDirectory: true))
        }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ConfigStore(directory: base.appendingPathComponent("CenterFrame", isDirectory: true))
    }

    var fileURL: URL { directory.appendingPathComponent(ConfigCodec.fileName) }
    private var brokenFileURL: URL { directory.appendingPathComponent(ConfigCodec.brokenFileName) }

    private func modificationDate() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date
    }

    /// A missing file is not an error: it means "first launch". A file of a newer version is
    /// read as far as possible (`Reading.newerSchema` says so).
    func load() -> Result<ConfigCodec.Reading, Error> {
        // Take the date first: an edit that lands while reading is then still noticed later.
        knownDate = modificationDate()
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .success(ConfigCodec.Reading(config: Config.fresh())) }
        do {
            return .success(try ConfigCodec.read(Data(contentsOf: fileURL)))
        } catch {
            return .failure(error)
        }
    }

    /// The file's new content if it was changed on disk since it was last read or written; nil
    /// when it is unchanged or gone (a deleted file is written again at the next save).
    func reloadIfChanged() -> Result<ConfigCodec.Reading, Error>? {
        guard let current = modificationDate(), current != knownDate else { return nil }
        return load()
    }

    func save(_ config: Config) throws -> SaveOutcome {
        switch reloadIfChanged() {
        case let .success(external)?: return .reloaded(external)
        case let .failure(error)?: return .unreadable(error)
        case nil: break
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try ConfigCodec.encode(config).write(to: fileURL, options: .atomic)
        knownDate = modificationDate()
        return .saved
    }

    /// Keeps an unreadable file for the user to inspect before a fresh one is written.
    func moveBrokenFileAside() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: brokenFileURL.path) { try fm.removeItem(at: brokenFileURL) }
        if fm.fileExists(atPath: fileURL.path) { try fm.moveItem(at: fileURL, to: brokenFileURL) }
        knownDate = nil
    }
}

/// Watches the config file while CenterFrame runs, so a hand edit is taken over at once instead
/// of at the next save (SPEC §1). It watches the folder too: editors usually save by writing a
/// new file and renaming it into place, which the old file's watch would not see. Events are
/// collected for 0.3 s; the owner then asks `ConfigStore.reloadIfChanged()`, which ignores
/// CenterFrame's own writes (their date is known).
@MainActor
final class ConfigWatcher {
    private let directory: URL
    private let file: URL
    private let onChange: @MainActor () -> Void
    private var folderSource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?

    init(directory: URL, file: URL, onChange: @escaping @MainActor () -> Void) {
        self.directory = directory
        self.file = file
        self.onChange = onChange
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        folderSource = watch(directory, events: .write)
        fileSource = watch(file, events: [.write, .extend, .delete, .rename])
    }

    private func watch(_ url: URL, events: DispatchSource.FileSystemEvent) -> DispatchSourceFileSystemObject? {
        let descriptor = Darwin.open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: events, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.changed() } }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
        return source
    }

    private func changed() {
        // The file may have been replaced: watch whatever is at the path now.
        fileSource?.cancel()
        fileSource = watch(file, events: [.write, .extend, .delete, .rename])
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.onChange() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }
}
