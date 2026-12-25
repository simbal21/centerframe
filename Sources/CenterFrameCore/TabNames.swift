import Foundation

/// What a window's tab says (SPEC §7 "Look"; maintainer, 2026-11-05: "the app name is enough, and if
/// several windows of the same app are tabs they should get different but short names"): its
/// app's name. When more than one tab of a lane comes from the same app, each gets a short part
/// of its window's title ("Safari · GitHub"), or a number where the titles do not tell them
/// apart ("Safari 2"). Pure; VoiceOver keeps the full title.
public enum TabNames {
    /// One tab of a lane, in lane order.
    public struct Entry: Equatable, Sendable {
        /// Which app it comes from (any stable key, e.g. its process).
        public var app: String
        public var appName: String
        public var title: String?

        public init(app: String, appName: String, title: String?) {
            self.app = app
            self.appName = appName
            self.title = title
        }
    }

    public struct Label: Equatable, Sendable {
        /// The whole label: "Safari", "Safari · GitHub", "Safari 2".
        public var name: String
        /// What tells it apart from the app's other tabs ("GitHub", "2"); nil when the app has
        /// only this tab in the lane. A tab too short for the whole label shows this alone (its
        /// icon says the app).
        public var short: String?

        public init(name: String, short: String? = nil) {
            self.name = name
            self.short = short
        }
    }

    /// The longest part of a title that is shown (characters).
    public static let maxShort = 12
    /// Between the app's name and the part of the title.
    public static let separator = " · "

    public static func labels(_ entries: [Entry]) -> [Label] {
        var labels = entries.map { Label(name: $0.appName) }
        var byApp: [String: [Int]] = [:]
        for (index, entry) in entries.enumerated() { byApp[entry.app, default: []].append(index) }
        for indices in byApp.values where indices.count > 1 {
            let shorts = indices.map { short(of: entries[$0].title, appName: entries[$0].appName) }
            let counts = Dictionary(shorts.compactMap { $0?.lowercased() }.map { ($0, 1) }, uniquingKeysWith: +)
            var number = 1
            for (index, short) in zip(indices, shorts) {
                let name = entries[index].appName
                if let short, counts[short.lowercased()] == 1 {
                    labels[index] = Label(name: name + separator + short, short: short)
                } else if number == 1 {
                    // The first one the titles can't tell apart keeps the plain name; the others count on.
                    number += 1
                    labels[index] = Label(name: name)
                } else {
                    labels[index] = Label(name: "\(name) \(number)", short: "\(number)")
                    number += 1
                }
            }
        }
        return labels
    }

    /// Separators between the parts of a window title ("Inbox – Mail", "GitHub | Pull requests").
    static let titleSeparators = [" — ", " – ", " - ", " | ", " · ", " • ", ": "]

    /// The first meaningful part of a window title, at most `maxShort` characters: whole words
    /// while they fit, a first word longer than that cut with "…". Parts that only repeat the app's
    /// name, or hold no letter or digit, say nothing. nil when nothing is left.
    public static func short(of title: String?, appName: String) -> String? {
        guard let title else { return nil }
        var parts = [title]
        for separator in titleSeparators { parts = parts.flatMap { $0.components(separatedBy: separator) } }
        let app = appName.lowercased()
        guard let part = parts.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { part in
            part.lowercased() != app && part.contains(where: { $0.isLetter || $0.isNumber })
        }) else { return nil }
        let words = part.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return nil }
        if first.count > maxShort { return String(first.prefix(maxShort - 1)) + "…" }
        var result = first
        for word in words.dropFirst() {
            guard result.count + 1 + word.count <= maxShort else { break }
            result += " " + word
        }
        return result
    }
}
