import CoreGraphics
import Foundation
import CenterFrameCore

/// Everything kept about one window while it is on a shelf (SPEC §6, §7). Created when it joins
/// a shelf, removed in one statement when it leaves (`ShelfController.forgetState`), so no way off
/// a shelf can forget less than another. A hidden window that leaves is owed a way back in the
/// `HiddenLedger`, which outlives membership on purpose (D7).
struct ShelvedWindow {
    /// Its card: where it shows, at its real size (also while it waits hidden). A hidden window
    /// comes back here.
    var card: ScreenRect?
    /// The frame it really took at its last placement (larger than its card for an app with a
    /// minimum size): where it still counts as on the shelf.
    var placed: ScreenRect?
    /// When CenterFrame last placed it (system uptime): its app may still settle its size in
    /// place for `ShelfStrip.settleTime` after that (SPEC §6 "Always inside the strip").
    var placedAt: TimeInterval?
    /// Where its slot should stand in the column (its top). Kept while the slot waits behind a
    /// tab, so focus mode off brings it back there (SPEC §8).
    var columnTop: Double?
    /// Behind a tab: the order of its tab in the lane (the tab's top, or where it was dragged).
    var tabTop: Double?
    /// The size the user gave it by hand on the shelf: its size there from now on.
    var shelfSize: ScreenSize?
    /// Its tab-window size: the size it had when it was put into its tab, then the one the user gave
    /// it by hand while out (SPEC §7 "Tab-window size"; also through focus mode, relaunch and
    /// tear-out). nil: the standard tab size.
    var tabSize: ScreenSize?
    /// Its size when it was dropped on the shelf, until its first layout: does it go straight behind a
    /// tab then (too wide for the column), it keeps that size (SPEC §7 "Tab-window size").
    var droppedSize: ScreenSize?
    /// Moved or resized by hand while out of its tab: it stays exactly there while out.
    var outPlace: ScreenRect?
    /// Its title for the tab, read on the worker during layouts (MACOS.md fact 7).
    var title: String?
    /// Found minimized (told by Accessibility, or read during a layout): it leaves its shelf at
    /// the next layout.
    var isMinimized = false
    /// Behind a tab: the tab, where the window comes out, and its place in a tab group.
    var tab: TabSpot?
    /// It was out of its tab after the last layout: its next hide pours back into the tab.
    var wasOut = false
    /// When it last came out of its tab (system uptime): its app opened from anywhere opens the
    /// tab whose window was out last (`AppOpen`).
    var lastOut: Double?
    /// Called out on another display's mirror tab: that tab, kept until it has gone back (the
    /// picture pours into it).
    var mirrorOrigin: (host: String, tab: ScreenRect)?
    /// A move or resize was noticed and is being looked at once things settle (`windowMoved`).
    var movedCheckPending = false
    /// Its picture while it waits behind its tab, for pouring it out again. Memory only (D3).
    var picture: WindowStill?
    /// What its app keeps at least when it comes out of its tab (`RevealFit`): learned when it
    /// is sized to its out size in the hiding corner, or where it landed. Sizes only the window out of
    /// its tab, never the column (that is `minimums`, fact 102).
    var outMinimum: ScreenSize?
    /// The size it was last asked for in its hiding corner. An app that keeps it smaller (a
    /// fixed or maximum size, a terminal snapping to whole cells) is not asked again at every
    /// layout; a new size (its card changed) is asked once (`move`).
    var parkAsked: ScreenSize?
    /// Carried here behind its tab from a display that went away (`ShelfCarry`): the shelf and
    /// places it goes back to when that display is back. It stays behind a tab meanwhile.
    var carriedFrom: ShelfRecord.CarriedFrom?
    /// Dropped into a monitor's drop box (SPEC §4): it stays behind a tab whatever the column would do.
    /// Kept in the record; gone when it leaves the shelf or is torn out of its tab.
    var asTab = false
    /// The user took its tab out of an automatic app group: it is no longer grouped by app. Memory
    /// only (automatic groups are never saved either).
    var ownTab = false
    /// Shown smaller than its own size at the last layout because several pinned windows did not
    /// all fit (`PinnedStack.fitScale`). Memory only: that size is never kept as its tab size or
    /// out place, so it grows back when there is room.
    var fitScaled = false
    /// Quitting (or a power-off) brought it back on screen from behind its tab: the frame it
    /// really took there, for the record (`ShelfRecord.returnedOnQuit`). Cleared when a power-off
    /// does not happen after all.
    var returnedOnQuit: ScreenRect?
    /// Back on its shelf from the record (on screen) and not placed by a layout yet: its first
    /// layout judges by its own frame whether it still stands there, not by the window server's
    /// view (MACOS.md facts 131, 166; `ShelfStrip.leaving`).
    var rejoined = false
}

/// Where a window behind a tab has its tab.
struct TabSpot {
    let key: ShelfKey
    let tab: ScreenRect
    /// Where the window comes out.
    let out: ScreenRect
    /// In a tab group: which one, its place there and its own tab in the open fan.
    let group: TabGroupMark?

    /// Its own tab: in a group, the one in the fan; else its tab.
    var own: ScreenRect { group?.member ?? tab }
}

/// Everything kept about one strip (one shelf).
struct StripState {
    /// A window just dropped on it counts as on it wherever it is, until the next layout.
    var newcomer: CGWindowID?
    /// The most recently used window (shelved, stacked or resized last): the anchor of calm
    /// placement, which stays put while the others move aside.
    var anchor: CGWindowID?
    /// One layout at a time; a request during one runs once more after it.
    var isRunning = false
    var runAgain = false
    /// Asked for while the setup assistant was open (SPEC §2): runs when it closes.
    var waitsForSetup = false
    /// The last layout: per slot its cards (back card first) and where each went.
    var laidOut: [[LaidOutCard]]?
    /// The window out of its tab on hover (its tab is hovered, or the mouse is still over it).
    /// Never a pinned one.
    var reveal: Reveal?
    /// Windows pinned out by a click on their tab: each stays out until its tab is clicked again
    /// (SPEC §7 "Pinned"). Several at once, one below the other (`PinnedStack`).
    var pins: [CGWindowID: PinnedOut] = [:]
    /// The pinned window placed, pinned or dragged last: it stays, the others move aside.
    var pinAnchor: CGWindowID?
    /// Pinned windows being carried along by a tab drag (`PinnedCarry`), with their carry's
    /// token (a later carry has a higher one): layouts leave them alone.
    var carried: [CGWindowID: Int] = [:]
    /// Windows out of their tab that were already raised and activated (once per reveal).
    var raised: Set<CGWindowID> = []
}

/// A window pinned out of its tab: the display whose tab pinned it (nil: its own lane; else a
/// mirror there, which keeps it where it came out), where its top is wished in its lane, and
/// when it was pinned (the oldest goes first when room runs out).
struct PinnedOut: Equatable {
    var host: String?
    var top: Double
    var age: Int
}

struct LaidOutCard {
    let window: CGWindowID
    let placement: ShelfPlacement
}

/// A window out of its tab, and the display (other than the strip's own) whose mirror tab
/// called it out, if any.
struct Reveal: Equatable {
    var window: CGWindowID
    var host: String?
}

/// Moves CenterFrame makes of shelf windows. Every move takes a fresh token; a newer move, a
/// release or quitting takes it away, and the older move gives up at its next step. Tokens are
/// never reused, so an entry goes as soon as no move holds it.
struct MotionTokens {
    private var current: [CGWindowID: Int] = [:]
    private var lastToken = 0
    /// Windows CenterFrame is moving right now (layouts and the watchdog leave them alone).
    private(set) var moving: Set<CGWindowID> = []

    func isMoving(_ id: CGWindowID) -> Bool { moving.contains(id) }

    mutating func begin(_ id: CGWindowID) -> Int {
        lastToken += 1
        current[id] = lastToken
        moving.insert(id)
        return lastToken
    }

    func isCurrent(_ token: Int, for id: CGWindowID) -> Bool { current[id] == token }

    /// The move holding `token` is over (a newer one or a cancel may have taken over already).
    mutating func end(_ token: Int, for id: CGWindowID) {
        guard current[id] == token else { return }
        current[id] = nil
        moving.remove(id)
    }

    /// Any move of the window gives up at its next step.
    mutating func cancel(_ id: CGWindowID) {
        current[id] = nil
        moving.remove(id)
    }
}
