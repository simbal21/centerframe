import Foundation
import Testing
@testable import CenterFrameCore

@Suite("Config")
struct ConfigTests {
    private func decode(_ json: String) throws -> Config {
        try ConfigCodec.decode(Data(json.utf8))
    }

    @Test func emptyObjectGivesDefaults() throws {
        let c = try decode("{}")
        #expect(c == Config())
        #expect(c.profiles.isEmpty)
        #expect(!c.focusMode)
    }

    @Test func partialProfileFillsDefaults() throws {
        let c = try decode(#"{"profiles":{"k":{"heightOverride":900}}}"#)
        let p = try #require(c.profiles["k"])
        #expect(p.heightOverride == 900)
        #expect(p.enabled)
        #expect(p.verticalPosition == 0.5)
    }

    @Test func outOfRangeValuesAreClamped() throws {
        let c = try decode(#"{"profiles":{"k":{"verticalPosition":-3}}}"#)
        #expect(c.profiles["k"]?.verticalPosition == 0)
    }

    @Test func mutationIsClamped() {
        var p = MonitorProfile()
        p.verticalPosition = 2
        #expect(p.verticalPosition == 1)
    }

    @Test func newerSchemaIsRejected() {
        #expect(throws: ConfigError.newerSchema(found: 99, supported: Config.currentSchemaVersion)) {
            try decode(#"{"schemaVersion":99}"#)
        }
    }

    @Test func invalidTypeNamesThePath() {
        do {
            _ = try decode(#"{"profiles":{"k":{"verticalPosition":"high"}}}"#)
            Issue.record("expected an error")
        } catch let error as ConfigError {
            guard case let .invalid(reason) = error else { Issue.record("wrong case: \(error)"); return }
            #expect(reason.contains("profiles.k.verticalPosition"))
        } catch {
            Issue.record("unexpected error type: \(error)")
        }
    }

    @Test func malformedJSONIsInvalid() {
        #expect(throws: ConfigError.self) { try decode("{ not json") }
    }

    @Test func roundTrip() throws {
        var c = Config()
        c.builtInReference = Fixtures.reference14
        c.focusMode = true
        c.builtInEnabled = true
        c.setupCompleted = true
        var p = MonitorProfile()
        p.heightOverride = 1000
        p.verticalPosition = 0.3
        p.name = "Studio"
        c.setProfile(p, for: Fixtures.monitor27())
        #expect(try ConfigCodec.decode(ConfigCodec.encode(c)) == c)
    }

    @Test func focusModeKeepsItsOldKeyName() throws {
        // Files written before the rebuild call it "focusGlass"; it is still read and written so.
        #expect(try decode(#"{"focusGlass":true}"#).focusMode)
        var c = Config()
        c.focusMode = true
        let json = String(decoding: try ConfigCodec.encode(c), as: UTF8.self)
        #expect(json.contains("\"focusGlass\" : true"))
    }

    @Test func unknownMonitorsAndBuiltInAreInactiveByDefault() {
        let c = Config()
        #expect(!c.isActive(Fixtures.monitor27()))
        #expect(!c.isActive(Fixtures.builtIn14))
    }

    @Test func profileMakesMonitorActive() {
        var c = Config()
        c.setProfile(MonitorProfile(), for: Fixtures.monitor27())
        #expect(c.isActive(Fixtures.monitor27()))
        #expect(!c.isActive(Fixtures.builtIn14))
        var off = MonitorProfile()
        off.enabled = false
        c.setProfile(off, for: Fixtures.monitor27())
        #expect(!c.isActive(Fixtures.monitor27()))
    }

    @Test func unknownKeysAreIgnored() throws {
        let c = try decode(#"{"futureOption":true,"profiles":{"k":{"sparkles":3}}}"#)
        #expect(c.profiles["k"] == MonitorProfile())
    }

    @Test func missingRequiredFieldNamesIt() {
        do {
            _ = try decode(#"{"builtInReference":{"visibleSize":{"width":1}}}"#)
            Issue.record("expected an error")
        } catch {
            #expect(String(describing: error).contains("missing"))
        }
    }

    @Test func schemaVersionZeroIsInvalid() {
        #expect(throws: ConfigError.self) { try decode(#"{"schemaVersion":0}"#) }
    }

    @Test func encodeWritesCurrentSchema() throws {
        var c = Config()
        c.schemaVersion = 0
        let json = String(decoding: try ConfigCodec.encode(c), as: UTF8.self)
        #expect(json.contains("\"schemaVersion\" : \(Config.currentSchemaVersion)"))
    }

    @Test func freshConfigManagesTheMacBookWithoutAFrame() {
        let c = Config.fresh()
        #expect(c.builtInEnabled)
        #expect(!c.builtInFrame)
        #expect(!c.hasFrame(Fixtures.builtIn14))
        #expect(c.hasFrame(Fixtures.monitor27()))
    }
}

@Suite("Config: files from before the rebuild")
struct OldConfigTests {
    /// A schema 9 file as the old app wrote it, every removed setting set to something unusual.
    private let schema9 = #"""
    {
      "schemaVersion": 9,
      "snapTrigger": "withModifier",
      "dropBehavior": "fillZone",
      "aliases": { "a": "b" },
      "classicShortcuts": false,
      "classicEdgeDrag": true,
      "focusGlass": true,
      "hotkeys": { "toggleCenter": { "keyCode": 12, "modifiers": ["control"] }, "nonsense": 4 },
      "builtInEnabled": true,
      "builtInFrame": true,
      "setupCompleted": true,
      "autoPark": true,
      "autoParkMinutes": 9999,
      "takeAlong": false,
      "lupe": true,
      "miniWindows": false,
      "builtInReference": {
        "visibleSize": { "width": 1512, "height": 944 },
        "visibleSizeMM": { "width": 302, "height": 188 },
        "displaySize": { "width": 1512, "height": 982 }
      },
      "profiles": {
        "k": {
          "enabled": true, "layout": "twin", "sizeMode": "manual", "manualSize": { "width": 1, "height": 2 },
          "heightOverride": 900, "diagonalInches": 27, "verticalPosition": 0.25, "gap": 20,
          "splitSides": true, "deadAreas": [{ "origin": { "x": 0, "y": 0 }, "size": { "width": 10, "height": 10 } }],
          "customZones": "garbage", "name": "Studio"
        }
      }
    }
    """#

    @Test func removedSettingsAreIgnoredAndKeptOnesRead() throws {
        let c = try ConfigCodec.decode(Data(schema9.utf8))
        #expect(c.schemaVersion == Config.currentSchemaVersion)
        #expect(c.focusMode && c.builtInEnabled && c.builtInFrame && c.setupCompleted)
        #expect(c.builtInReference == BuiltInReference(visibleSize: ScreenSize(width: 1512, height: 944),
                                                       displaySize: ScreenSize(width: 1512, height: 982)))
        var p = MonitorProfile()
        p.heightOverride = 900
        p.verticalPosition = 0.25
        p.name = "Studio"
        #expect(c.profiles == ["k": p])
    }

    @Test func onlyKeptSettingsAreWritten() throws {
        let json = String(decoding: try ConfigCodec.encode(ConfigCodec.decode(Data(schema9.utf8))), as: UTF8.self)
        for removed in ["snapTrigger", "dropBehavior", "aliases", "classic", "hotkeys", "autoPark", "takeAlong",
                        "lupe", "miniWindows", "visibleSizeMM", "layout", "sizeMode", "gap", "splitSides", "deadAreas",
                        "customZones", "diagonalInches", "manualSize"] {
            #expect(!json.contains("\"\(removed)"), "\(removed) is still written")
        }
    }

    @Test func anOldEnabledBuiltInProfileStaysOff() throws {
        let mac = Fixtures.builtIn14, ext = Fixtures.monitor27()
        let json = #"{"schemaVersion":7,"profiles":{"\#(mac.identity.key)":{},"\#(ext.identity.key)":{}}}"#
        let migrated = try ConfigCodec.decode(Data(json.utf8))
        #expect(migrated.schemaVersion == Config.currentSchemaVersion)
        #expect(!migrated.isActive(mac))
        #expect(migrated.isActive(ext))
        var on = migrated
        on.builtInEnabled = true
        #expect(on.isActive(mac))
        #expect(try ConfigCodec.decode(ConfigCodec.encode(on)).isActive(mac))
    }

    @Test func aMacBookSwitchedOnBeforeSchema9KeepsItsFrame() throws {
        #expect(try ConfigCodec.decode(Data(#"{"schemaVersion":8,"builtInEnabled":true}"#.utf8)).builtInFrame)
        #expect(try !ConfigCodec.decode(Data(#"{"schemaVersion":8,"builtInEnabled":false}"#.utf8)).builtInFrame)
        // A file that says it explicitly keeps its choice.
        #expect(try !ConfigCodec.decode(Data(#"{"schemaVersion":8,"builtInEnabled":true,"builtInFrame":false}"#.utf8)).builtInFrame)
    }
}

@Suite("Config from a newer version")
struct ConfigNewerTests {
    // A newer file was not read at all, so the app ran as brand-new (no monitors,
    // the MacBook on, the setup assistant at launch).
    @Test func aNewerFileIsReadAsFarAsPossible() throws {
        let json = #"{"schemaVersion":99,"setupCompleted":true,"builtInEnabled":false,"focusGlass":true,"futureThing":{"x":1},"profiles":{"m":{"enabled":true,"verticalPosition":0.25}}}"#
        let reading = try ConfigCodec.read(Data(json.utf8))
        #expect(reading.newerSchema == .newerSchema(found: 99, supported: Config.currentSchemaVersion))
        #expect(reading.config.setupCompleted)
        #expect(!reading.config.builtInEnabled)
        #expect(reading.config.focusMode)
        #expect(reading.config.profiles["m"]?.verticalPosition == 0.25)
        // The strict reader still refuses it, so nothing writes over it by accident.
        #expect(throws: ConfigError.self) { try ConfigCodec.decode(Data(json.utf8)) }
    }

    @Test func aCurrentFileIsNotNewer() throws {
        let reading = try ConfigCodec.read(ConfigCodec.encode(Config.fresh()))
        #expect(reading.newerSchema == nil)
        #expect(reading.config == Config.fresh())
    }
}

@Suite("Setup assistant: config flag")
struct SetupConfigTests {
    @Test func olderFilesHaveNoFlagAndRoundTripKeepsIt() throws {
        let old = try ConfigCodec.decode(Data(#"{"schemaVersion": 8, "focusGlass": true}"#.utf8))
        #expect(!old.setupCompleted)
        var config = Config()
        config.setupCompleted = true
        let back = try ConfigCodec.decode(try ConfigCodec.encode(config))
        #expect(back.setupCompleted)
    }
}

@Suite("Config: MacBook frame choice survives migration")
struct BuiltInFrameMigrationTests {
    @Test func storedChoiceWinsOverTheOldSchemaGuess() throws {
        let kept = try ConfigCodec.decode(Data(#"{"schemaVersion": 8, "builtInEnabled": true, "builtInFrame": false}"#.utf8))
        #expect(kept.builtInEnabled && !kept.builtInFrame)
        let guessed = try ConfigCodec.decode(Data(#"{"schemaVersion": 8, "builtInEnabled": true}"#.utf8))
        #expect(guessed.builtInFrame)
    }
}

@Suite("Config: an unreadable file")
struct UnreadableConfigTests {
    @Test func isNoFreshInstall() {
        let standIn = Config.standInForUnreadableFile()
        // Setup done: the assistant does not open again (only for missing access).
        #expect(standIn.setupCompleted)
        #expect(SetupFlow.atLaunch(forced: false, completed: standIn.setupCompleted) == .confirmAccessFirst)
        // The MacBook is not switched on as for a brand-new install.
        #expect(!standIn.builtInEnabled && Config.fresh().builtInEnabled && !Config.fresh().setupCompleted)
    }
}

@Suite("Config: why a file can't be read")
struct ConfigReadFailureTests {
    @Test func theWarningTellsNewerBrokenAndWrongApart() {
        let newer = ConfigError.newerSchema(found: 99, supported: Config.currentSchemaVersion)
        #expect(ConfigReadFailure.classify(newer, fileData: nil) == .newer)
        let invalid = ConfigError.invalid("profiles")
        #expect(ConfigReadFailure.classify(invalid, fileData: Data(#"{"profiles": 3}"#.utf8)) == .wrongValue)
        #expect(ConfigReadFailure.classify(invalid, fileData: Data("{ not json".utf8)) == .notJSON)
        #expect(ConfigReadFailure.classify(invalid, fileData: nil) == .notJSON)
        struct Unopenable: Error {}
        #expect(ConfigReadFailure.classify(Unopenable(), fileData: nil) == .cannotOpen)
    }
}
