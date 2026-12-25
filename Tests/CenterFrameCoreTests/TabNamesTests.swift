import Testing
@testable import CenterFrameCore

@Suite("Tab names")
struct TabNamesTests {
    private func entry(_ app: String, _ title: String?) -> TabNames.Entry {
        TabNames.Entry(app: app, appName: app, title: title)
    }

    @Test func aTabAloneOfItsAppSaysItsAppName() {
        let labels = TabNames.labels([entry("Safari", "Pull requests · simbal21/CenterFrame"), entry("Mail", "Inbox – 12 messages")])
        #expect(labels == [TabNames.Label(name: "Safari"), TabNames.Label(name: "Mail")])
    }

    @Test func tabsOfOneAppGetAShortPartOfTheirTitles() {
        let labels = TabNames.labels([entry("Safari", "GitHub - Where software is built"), entry("Mail", nil),
                                      entry("Safari", "Apple Developer Documentation")])
        #expect(labels[0] == TabNames.Label(name: "Safari · GitHub", short: "GitHub"))
        #expect(labels[1] == TabNames.Label(name: "Mail"))
        #expect(labels[2] == TabNames.Label(name: "Safari · Apple", short: "Apple"))
    }

    @Test func titlesThatDoNotTellThemApartGetNumbers() {
        let labels = TabNames.labels([entry("Terminal", "zsh"), entry("Terminal", "zsh"), entry("Terminal", nil),
                                      entry("Terminal", "Build log")])
        #expect(labels.map(\.name) == ["Terminal", "Terminal 2", "Terminal 3", "Terminal · Build log"])
        #expect(labels[1].short == "2")
    }

    @Test func theShortPartIsTheFirstMeaningfulWordsWithinTwelveCharacters() {
        // The part repeating the app's name, or holding no letter, says nothing.
        #expect(TabNames.short(of: "Mail — Inbox (3)", appName: "Mail") == "Inbox (3)")
        #expect(TabNames.short(of: "— · Notes", appName: "Mail") == "Notes")
        #expect(TabNames.short(of: "Quarterly report final draft.pages", appName: "Pages") == "Quarterly")
        #expect(TabNames.short(of: "Supercalifragilistic", appName: "Notes") == "Supercalifr…")
        #expect(TabNames.short(of: "Mail", appName: "Mail") == nil)
        #expect(TabNames.short(of: "   ", appName: "Mail") == nil)
        #expect(TabNames.short(of: nil, appName: "Mail") == nil)
    }
}
