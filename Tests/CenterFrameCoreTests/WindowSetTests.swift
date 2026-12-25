import Foundation
import Testing
@testable import CenterFrameCore

@Suite("Window sets")
struct WindowSetTests {
    private func entry(_ bundle: String, _ title: String? = nil, shelf: ShelfSide? = nil, display: String? = nil) -> WindowSetEntry {
        WindowSetEntry(bundleID: bundle, title: title, frame: ScreenRect(x: 10, y: 20, width: 300, height: 200), shelf: shelf, displayKey: display)
    }
    private func win(_ id: UInt32, _ bundle: String, _ title: String? = nil) -> WindowCandidate {
        WindowCandidate(id: id, bundleID: bundle, title: title)
    }

    // MARK: Matching

    @Test func sameTitleWinsOverOrder() {
        let entries = [entry("a", "Two"), entry("a", "One")]
        let result = WindowSetMatching.assign(entries, to: [win(1, "a", "One"), win(2, "a", "Two")])
        #expect(result == [0: 2, 1: 1])
    }

    @Test func untitledTakeTheNthWindowInOrder() {
        let entries = [entry("a"), entry("a"), entry("a")]
        let result = WindowSetMatching.assign(entries, to: [win(5, "a"), win(6, "a")])
        #expect(result == [0: 5, 1: 6])
    }

    @Test func titledEntryWithoutTitleMatchFallsBackToUnusedWindow() {
        let entries = [entry("a", "Gone"), entry("a", "Kept")]
        let result = WindowSetMatching.assign(entries, to: [win(1, "a", "Kept"), win(2, "a", "Other")])
        #expect(result == [0: 2, 1: 1])
    }

    @Test func missingAppsAndWindowsAreSkipped() {
        let entries = [entry("a"), entry("b"), entry("a")]
        let result = WindowSetMatching.assign(entries, to: [win(1, "a")])
        #expect(result == [0: 1])
    }

    @Test func windowsThatAppearLaterMatchOnlyTheWaitingEntries() {
        // "a" was running and got window 1; "b" was opened and its windows show up later.
        let entries = [entry("a", "Doc"), entry("b", "Inbox"), entry("b")]
        let first = WindowSetMatching.assign(entries, to: [win(1, "a", "Doc")])
        #expect(first == [0: 1])
        let waiting = Set(entries.indices).subtracting(first.keys)
        let later = [win(1, "a", "Doc"), win(7, "b"), win(8, "b", "Inbox")]
        let second = WindowSetMatching.assign(entries, to: later, among: waiting, taken: Set(first.values))
        #expect(second == [1: 8, 2: 7])
        // A window already given away is never handed out again.
        #expect(WindowSetMatching.assign([entry("a")], to: [win(1, "a")], taken: [1]).isEmpty)
    }

    @Test func onlyAppsThatAreNotRunningAreOpenedOnceEachInOrder() {
        let entries = [entry("mail"), entry("safari"), entry("mail"), entry("notes"), entry("safari")]
        #expect(WindowSetMatching.appsToLaunch(entries, running: ["safari"]) == ["mail", "notes"])
        #expect(WindowSetMatching.appsToLaunch(entries, running: ["mail", "safari", "notes"]).isEmpty)
        #expect(WindowSetMatching.appsToLaunch([], running: []).isEmpty)
    }

    @Test func aWindowServesOnlyOneEntry() {
        let entries = [entry("a", "X"), entry("a", "X")]
        let result = WindowSetMatching.assign(entries, to: [win(1, "a", "X")])
        #expect(result == [0: 1])
    }

    // MARK: Library

    @Test func saveReplacesSameNameIgnoringCaseKeepingPlace() {
        var library = WindowSetLibrary()
        library.save(WindowSet(name: "Lernen", entries: [entry("a")]))
        library.save(WindowSet(name: "Coding", entries: [entry("b")]))
        library.save(WindowSet(name: "  lernen ", entries: [entry("c")]))
        #expect(library.sets.map(\.name) == ["lernen", "Coding"])
        #expect(library.sets[0].entries.first?.bundleID == "c")
    }

    @Test func emptyNameAndFullLibraryAreRefused() {
        var library = WindowSetLibrary()
        let blank = library.save(WindowSet(name: "   ", entries: [entry("a")]))
        #expect(!blank)
        for i in 0..<WindowSetLibrary.maxSets {
            let saved = library.save(WindowSet(name: "S\(i)", entries: [entry("a")]))
            #expect(saved)
        }
        let extra = library.save(WindowSet(name: "One more", entries: [entry("a")]))
        #expect(!extra)
        let replaced = library.save(WindowSet(name: "s0", entries: [entry("z")]))   // replacing is fine
        #expect(replaced)
        #expect(library.sets.count == WindowSetLibrary.maxSets)
    }

    @Test func longNamesAreCut() {
        #expect(WindowSetLibrary.cleanName(String(repeating: "x", count: 100)).count == WindowSetLibrary.maxNameLength)
    }

    @Test func deleteForgetsLastRestored() {
        var library = WindowSetLibrary()
        let set = WindowSet(name: "A", entries: [entry("a")])
        library.save(set)
        library.lastRestoredID = set.id
        #expect(library.lastRestored?.name == "A")
        library.delete(set.id)
        #expect(library.lastRestored == nil)
        #expect(library.sets.isEmpty)
    }

    // MARK: Codec

    @Test func roundTrip() throws {
        var library = WindowSetLibrary()
        let set = WindowSet(name: "Lernen", entries: [entry("a", "T"), entry("b", shelf: .left, display: "d1")], savedAt: Date(timeIntervalSince1970: 1_700_000_000))
        library.save(set)
        library.lastRestoredID = set.id
        let decoded = try WindowSetCodec.decode(WindowSetCodec.encode(library))
        #expect(decoded == library)
    }

    @Test func shelfPlaceOnlyWithShelf() {
        #expect(entry("a", display: "d1").displayKey == nil)
        #expect(entry("a", shelf: .right, display: "d1").displayKey == "d1")
        let free = WindowSetEntry(bundleID: "a", frame: ScreenRect(x: 0, y: 0, width: 1, height: 1), shelfTop: 40)
        #expect(free.shelfTop == nil)
        let tab = WindowSetEntry(bundleID: "a", frame: ScreenRect(x: 0, y: 0, width: 900, height: 600), shelf: .left,
                                 displayKey: "d1", shelfTop: -1400)
        #expect(tab.shelfTop == -1400)
    }

    @Test func shelfTopRoundTripsAndOldEntriesReadWithout() throws {
        let tab = WindowSetEntry(bundleID: "a", frame: ScreenRect(x: 0, y: 0, width: 900, height: 600), shelf: .left,
                                 displayKey: "d1", shelfTop: -1400)
        let library = WindowSetLibrary(sets: [WindowSet(name: "T", entries: [tab], savedAt: Date(timeIntervalSince1970: 0))])
        #expect(try WindowSetCodec.decode(WindowSetCodec.encode(library)) == library)
        // An entry saved before the rebuild.
        let old = #"{"version":1,"sets":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Old","savedAt":"2026-10-01T10:00:00Z","entries":[{"bundleID":"a","frame":{"origin":{"x":1,"y":2},"size":{"width":3,"height":4}},"shelf":"right","displayKey":"d"}]}]}"#
        let entry = try #require(WindowSetCodec.decode(Data(old.utf8)).sets.first?.entries.first)
        #expect(entry.shelf == .right && entry.displayKey == "d" && entry.shelfTop == nil)
        // An entry of an earlier rebuild with `behindTab` reads; the flag is ignored.
        let flagged = #"{"version":1,"sets":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Tab","savedAt":"2026-11-01T10:00:00Z","entries":[{"bundleID":"a","frame":{"origin":{"x":1,"y":2},"size":{"width":3,"height":4}},"shelf":"left","displayKey":"d","shelfTop":-1400,"behindTab":true}]}]}"#
        #expect(try WindowSetCodec.decode(Data(flagged.utf8)).sets.first?.entries.first?.shelfTop == -1400)
    }

    @Test func oneDamagedSetDoesNotLoseTheOthers() throws {
        let good = try WindowSetCodec.encode(WindowSetLibrary(sets: [WindowSet(name: "Ok", entries: [entry("a")])]))
        var json = try #require(JSONSerialization.jsonObject(with: good) as? [String: Any])
        var sets = try #require(json["sets"] as? [Any])
        sets.append(["name": 42])
        sets.append("garbage")
        json["sets"] = sets
        let data = try JSONSerialization.data(withJSONObject: json)
        let library = try WindowSetCodec.decode(data)
        #expect(library.sets.map(\.name) == ["Ok"])
    }

    @Test func missingVersionIsReadAsOneAndNewerIsRefused() throws {
        #expect(try WindowSetCodec.decode(Data(#"{"sets":[]}"#.utf8)).sets.isEmpty)
        #expect(throws: WindowSetCodec.CodecError.newerVersion(found: 2, supported: 1)) {
            try WindowSetCodec.decode(Data(#"{"version":2,"sets":[]}"#.utf8))
        }
        #expect(throws: WindowSetCodec.CodecError.unreadable) { try WindowSetCodec.decode(Data("nope".utf8)) }
    }

    @Test func unknownFieldsAreIgnored() throws {
        let data = Data(#"{"version":1,"future":true,"sets":[]}"#.utf8)
        #expect(try WindowSetCodec.decode(data).sets.isEmpty)
    }
}

@Suite("Window-set file from a newer version")
struct WindowSetNewerTests {
    // A newer file showed no sets at all.
    @Test func aNewerFileIsReadAsFarAsPossible() throws {
        var library = WindowSetLibrary()
        library.save(WindowSet(name: "Learning", entries: [WindowSetEntry(bundleID: "com.apple.Safari", frame: ScreenRect(x: 0, y: 0, width: 800, height: 600))]))
        var object = try #require(try JSONSerialization.jsonObject(with: WindowSetCodec.encode(library)) as? [String: Any])
        object["version"] = 3
        object["future"] = true
        let data = try JSONSerialization.data(withJSONObject: object)
        let reading = try WindowSetCodec.read(data)
        #expect(reading.isNewer)
        #expect(reading.library.sets.map(\.name) == ["Learning"])
        #expect(throws: WindowSetCodec.CodecError.newerVersion(found: 3, supported: 1)) { try WindowSetCodec.decode(data) }
        #expect(throws: WindowSetCodec.CodecError.unreadable) { try WindowSetCodec.read(Data("nope".utf8)) }
    }
}
