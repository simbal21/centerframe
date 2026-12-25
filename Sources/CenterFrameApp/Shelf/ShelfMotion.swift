import AppKit
import CenterFrameCore

/// Moving one shelf window (SPEC §6 "Moves", §7 "Genie funnel"): column moves step the real
/// window in a few eased frames; going behind or coming out of a tab pours a still picture
/// through the funnel while the real window jumps under it. Every move can be overtaken by a
/// newer one, a drag, a release or quitting, and then gives up.
extension ShelfController {
    /// Moves a window to `asked`: with a picture when Screen Recording is allowed (the real
    /// window jumps under it), else in one jump. Pours into or out of `tab` when it goes behind or
    /// comes out of its tab; coming out it lands at the size its app really keeps (`RevealFit`),
    /// and the picture pours out to exactly that. Returns whether it ran undisturbed (no newer
    /// move, drag, release or quit).
    @discardableResult
    func move(_ window: WindowRef, id: CGWindowID, key: ShelfKey, side: ShelfSide, to asked: ScreenRect,
              tab: ScreenRect?, tabHost: String? = nil, intoTab: Bool, outOfTab: Bool) async -> Bool {
        var target = asked
        let token = motion.begin(id)
        defer { motion.end(token, for: id) }
        // Every way out of an into-tab move lets the keyboard go back (no-op if already done).
        defer { if intoTab { releaseFocusReturn(id, reason: "after move") } }
        func undisturbed() -> Bool {
            motion.isCurrent(token, for: id) && id != draggingWindow && strips[key]?.carried[id] == nil && !isTerminating && book.shelf(of: id) == key
        }
        guard var from = await worker.reportedFrame(of: window), undisturbed() else { return false }
        if Snapping.matches(from, target, tolerance: 1) { return true }
        // Waiting in its corner already (SPEC §9): macOS lifted it, so it never matches the asked
        // frame; asking again would only move it at every layout. Only a window there at another
        // size (shrunk by a build before 2026-11-06, its card changed, or larger than its display)
        // is given its size, once per size asked, out of sight and with no picture; an app that
        // keeps it otherwise is left so.
        if let display = model.displays.first(where: { HidingSpot.isCornerSpot(target, display: $0.frame) }),
           HidingSpot.isInCorner(from, display: display.frame) {
            if HidingSpot.isParked(from, asked: target, display: display.frame) || shelved[id]?.parkAsked == target.size { return true }
            Log.safety.notice("hide: window \(id, privacy: .public) waits in the corner at \(Int(from.width), privacy: .public)×\(Int(from.height), privacy: .public); given its size \(Int(target.width), privacy: .public)×\(Int(target.height), privacy: .public) there")
            await jumpTo(window, target, id: id, undisturbed: undisturbed)
            return undisturbed()
        }
        var tabReadyMs = 0
        if intoTab || outOfTab {
            // The tab first: fully there (untucked, slid in, in front) before the window leaves
            // or its picture flows, with or without animation. The window is still on screen
            // meanwhile; read where it is once the tab is ready.
            let preparing = CACurrentMediaTime()
            await prepareTab?(id, tabHost)
            tabReadyMs = Int((CACurrentMediaTime() - preparing) * 1000)
            guard undisturbed() else { return false }
            if intoTab, let ready = await worker.reportedFrame(of: window) { from = ready }
        }
        // Coming out of the hiding corner: it waits there at its out size (SPEC §9), so its app has
        // it laid out and drawn at that size and only a move is left at the handover. Waiting at
        // another size (its card changed while it was hidden, or its app keeps it larger), it takes
        // its out size there first, still out of sight, so the size its app really keeps is known
        // before the picture flows (`RevealFit`). Only when the picture will flow (Screen
        // Recording, which also covers the corner, and no Reduce Motion): else it jumps.
        var presized = false
        if outOfTab, let display = model.displays.first(where: { HidingSpot.isInCorner(from, display: $0.frame) }) {
            if abs(from.width - target.width) <= 1, abs(from.height - target.height) <= 1 {
                presized = true
            } else if shelved[id]?.picture != nil, animator?.isAvailable == true, !Motion.reduceMotion {
                let corner = HidingSpot.cornerFrame(display: display.frame, size: target.size)
                await worker.park(window, at: corner)
                shelved[id]?.parkAsked = target.size
                guard undisturbed() else { return false }
                let read = await worker.reportedFrame(of: window)
                // Its app moved it into sight itself: no picture to a place it is not; it is visible
                // already, so it just comes out (one jump).
                if let read, !HidingSpot.isInCorner(read, display: display.frame) {
                    Log.tabs.notice("reveal: window \(id, privacy: .public) left the corner by itself (\(String(describing: read), privacy: .public)); comes out without its picture")
                    shelved[id]?.picture = nil
                    await jumpTo(window, target, id: id, undisturbed: undisturbed)
                    return undisturbed()
                }
                presized = read != nil
                let size = RevealFit.outSize(asked: target.size, read: read?.size ?? from.size)
                let known = shelved[id]?.outMinimum
                if read != nil { shelved[id]?.outMinimum = RevealFit.learned(asked: target.size, landed: size, known: known) }
                if size != target.size, let visible = Displays.display(at: target.center, in: model.displays)?.visibleFrame {
                    target = RevealFit.grown(target, to: size, side: side, visible: visible, middle: tab?.midY)
                    shelved[id]?.card = target
                    Log.tabs.notice("reveal: window \(id, privacy: .public) keeps \(Int(size.width), privacy: .public)×\(Int(size.height), privacy: .public), comes out at \(String(describing: target), privacy: .public)")
                }
            }
        }
        let jump: @MainActor () async -> Void = { [weak self, target] in
            await self?.jumpTo(window, target, id: id, undisturbed: undisturbed)
        }
        let displayFrames = model.displays.map(\.frame)
        if !(intoTab || outOfTab) {
            // A pure move or resize: the REAL window travels in a few stepped frames, no picture.
            // Out of sight (hiding spots) or Reduce Motion: one jump.
            if !Motion.reduceMotion, !ScreenGuard.isOutOfSight(from, displays: displayFrames),
               !ScreenGuard.isOutOfSight(target, displays: displayFrames) {
                await stepped(window, from: from, to: target, undisturbed: undisturbed)
            }
            await jump()
            if ScreenGuard.isOutOfSight(target, displays: displayFrames) {
                let got = await worker.reportedFrame(of: window)
                Log.shelf.debug("window \(id, privacy: .public) out of sight at \(String(describing: got), privacy: .public)")
            }
            return undisturbed()
        }
        if let animator, !animator.isAvailable, !loggedNoAnimation {
            loggedNoAnimation = true
            Log.shelf.notice("animations off: CenterFrame has no Screen Recording permission")
        }
        guard let animator, animator.isAvailable else {
            await jump()
            return undisturbed()
        }
        if intoTab, let tab {
            // Going behind its tab: picture now (it is on screen), kept for coming out again. It
            // starts exactly where the window server shows the window.
            let capturing = CACurrentMediaTime()
            if let still = await animator.snapshot(of: id, frame: from) {
                let captureMs = Int((CACurrentMediaTime() - capturing) * 1000)
                Log.tabs.notice("genie timing: window \(id, privacy: .public) into tab: tab ready \(tabReadyMs, privacy: .public) ms, capture \(captureMs, privacy: .public) ms")
                shelved[id]?.picture = still
                let active = NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid
                await animator.genie(still, window: still.frame, tab: tab, side: side, intoTab: true, active: active,
                                     duration: traffic.genieDuration(into: UInt32(id), now: ProcessInfo.processInfo.systemUptime), id: id,
                                     move: { [weak self] in
                                         // The picture covers the window now: it may turn inactive under it.
                                         self?.releaseFocusReturn(id, reason: "picture on screen")
                                         await jump()
                                     })
                // Kept no larger than it will be shown coming out, and all kept ones within their
                // budget (memory, D3).
                if shelved[id]?.picture?.image === still.image, let out = shelved[id]?.tab?.out {
                    let small = await animator.keepable(still, showingAt: out.size, on: out)
                    if shelved[id]?.picture?.image === still.image { shelved[id]?.picture = small }
                }
                keepStillsWithinBudget()
            } else {
                await jump()
            }
        } else if outOfTab, let tab {
            var kept = shelved[id]?.picture
            shelved[id]?.picture = nil
            // Taken at other proportions than it comes out at (cut to the usable area, its app's
            // minimum, resized by macOS' tiling): stretched it would look distorted. Taken again where
            // the window waits, at its size out; without one it jumps.
            if let old = kept, RevealFit.distorts(old.frame.size, shownAt: target.size) {
                kept = await animator.snapshot(of: id, frame: from)
                guard undisturbed() else { return false }
                if let now = kept, RevealFit.distorts(now.frame.size, shownAt: target.size) { kept = nil }
                Log.tabs.notice("reveal: window \(id, privacy: .public) picture had other proportions; \(kept == nil ? "comes out without it" : "taken again", privacy: .public)")
            }
            if let still = kept {
                // The window comes to the front while the picture still covers it, not after the
                // picture is gone (else it would jump in front of the other windows late).
                let arrive: @MainActor () async -> Void = { [weak self, target] in
                    guard let self, undisturbed() else { return }
                    await self.jumpTo(window, target, id: id, undisturbed: undisturbed)
                    guard undisturbed(), self.isRevealed(key, id), self.strips[key]?.raised.contains(id) == false else { return }
                    self.strips[key]?.raised.insert(id)
                    await self.worker.raise(window)
                    self.activate(id, rememberFront: true, byClick: false)
                }
                let landed = await animator.genie(still, window: target, tab: tab, side: side, intoTab: false, active: true,
                                                  duration: TabTraffic.genieDuration, id: id, presized: presized,
                                                  stillWanted: { undisturbed() }, move: arrive)
                // Its app chose another size after all: that is its size out of the tab from now on.
                // Only a landing in sight: the window server may still show it in the corner when
                // the wait for it ran out.
                if let landed, undisturbed(), !Snapping.matches(landed, target, tolerance: 1),
                   !ScreenGuard.isOutOfSight(landed, displays: model.displays.map(\.frame)),
                   !model.displays.contains(where: { HidingSpot.isInCorner(landed, display: $0.frame) }) {
                    let known = shelved[id]?.outMinimum
                    shelved[id]?.outMinimum = RevealFit.learned(asked: target.size, landed: landed.size, known: known)
                    shelved[id]?.card = landed
                }
            } else {
                await jump()
            }
        } else {
            await jump()
        }
        return undisturbed()
    }

    /// One jump to `target` while the move is still wanted. Out of sight (the hiding corner) it is
    /// moved there before it is sized (`WindowWorker.park`), so no size change shows on screen,
    /// and the size asked there is noted (`parkAsked`).
    private func jumpTo(_ window: WindowRef, _ target: ScreenRect, id: CGWindowID, undisturbed: () -> Bool) async {
        guard undisturbed() else { return }
        if ScreenGuard.isOutOfSight(target, displays: model.displays.map(\.frame)) {
            await worker.park(window, at: target)
            if model.displays.contains(where: { HidingSpot.isCornerSpot(target, display: $0.frame) }) { shelved[id]?.parkAsked = target.size }
        } else {
            await worker.setFrame(window, to: target)
        }
    }

    /// The stills kept behind tabs stay within `WindowAnimator.keptBudget` together: over it,
    /// the oldest kept ones are dropped (those windows simply jump out of their tabs once).
    func keepStillsWithinBudget() {
        var kept = shelved.compactMap { id, window in window.picture.map { (id: id, still: $0) } }
        var total = kept.reduce(0) { $0 + $1.still.bytes }
        guard total > WindowAnimator.keptBudget else { return }
        kept.sort { $0.still.taken < $1.still.taken }
        for (id, still) in kept where total > WindowAnimator.keptBudget {
            shelved[id]?.picture = nil
            total -= still.bytes
            Log.tabs.notice("stills over their budget: dropped the picture of window \(id, privacy: .public)")
        }
    }

    /// The real window travels in eased Accessibility frames over `stepDuration` (MACOS.md fact
    /// 78). Time-based: each step goes where the eased curve is at that moment, at most every
    /// `stepInterval` (about 60 a second), so an app that answers fast moves smoothly and a slower
    /// one simply gets fewer steps. An app slow to answer (the first step takes over 60 ms) gets no
    /// more steps; the caller's final set lands it.
    private func stepped(_ window: WindowRef, from: ScreenRect, to: ScreenRect, undisturbed: () -> Bool) async {
        if Snapping.matches(from, to, tolerance: 2) { return }
        let began = Date()
        var first = true
        while undisturbed() {
            let t = Date().timeIntervalSince(began) / Self.stepDuration
            guard t < 1 else { return }
            let eased = GenieWarp.ease(max(t, 1.0 / 12))
            func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * eased }
            let stepBegan = Date()
            await worker.place(window, to: ScreenRect(x: mix(from.minX, to.minX), y: mix(from.minY, to.minY),
                                                      width: mix(from.width, to.width), height: mix(from.height, to.height)))
            let took = Date().timeIntervalSince(stepBegan)
            if first, took > Self.slowStep { return }
            first = false
            if took < Self.stepInterval { try? await Task.sleep(for: .milliseconds(Int((Self.stepInterval - took) * 1000))) }
        }
    }

    /// Column moves and hover: how long, how often, and when an app counts as slow (fact 78).
    static let stepDuration: Double = 0.2
    static let stepInterval: Double = 1.0 / 60
    static let slowStep: Double = 0.06

    /// Stops any move of a window (it left the shelf, closed, or its app quit).
    func stopAnimation(_ id: CGWindowID) {
        motion.cancel(id)
        shelved[id]?.outPlace = nil
        shelved[id]?.picture = nil
    }
}
