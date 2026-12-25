import AppKit
import QuartzCore
@preconcurrency import ScreenCaptureKit
import CenterFrameCore

/// The Genie funnel into and out of a tab (SPEC §7, DECISIONS D3): one still of the window is
/// shown in our own overlay, the real window moves instantly under it, and the picture is
/// animated by Core Animation. Stills live in memory only, for the length of one animation or
/// while the window waits behind its tab; they are never written, logged or sent. Also the
/// stacking outline (no picture).
@MainActor
final class WindowAnimator {
    /// Below the tab panels (`Motion.tabLevel`): a picture flows under its tab, never over it.
    private static let animationLevel = Motion.pictureLevel
    private static let stripCount = 64   // enough for a smooth funnel edge
    /// Out of a tab the window is put under the picture once the picture is within 4 pt of it (it
    /// nearly covers it), 30 ms earlier (about how long an Accessibility move takes to show).
    private static let handoverTolerance = 4.0
    private static let handoverLead = 0.03
    /// The picture's fade once the real window is under it and drawn.
    private static let handoverFade: TimeInterval = 0.09

    private var highlight: NSPanel?

    /// Screen Recording allowed (never prompts).
    var isAvailable: Bool { CGPreflightScreenCaptureAccess() }

    // MARK: Snapshot

    /// The longest side and the pixel count of a still while it flows (D3: memory only). A tab
    /// window (at most 960 pt) is captured at the full backing resolution of a Retina display, so
    /// the picture is as sharp as the real window at the handover; only a very large window is
    /// captured a little softer. A still kept behind a tab is cut to its out size (`keepable`).
    private static let maxSide: Double = 3000
    private static let maxPixels: Double = 6_000_000
    /// The corner radius cut into a still that comes with square corners: a macOS 27 window's
    /// (20 pt, fact 164; rounder than macOS 26's), so no square corner of the picture ever shows
    /// outside the real window.
    private static let cornerRadius: Double = 20

    /// One still of window `id`, with where the window server shows it (what is on screen, not a
    /// possibly stale Accessibility frame): the picture starts exactly over the real window, at
    /// the same size as the still. `frame`: the Accessibility frame, used when the window server
    /// has none.
    func snapshot(of id: CGWindowID, frame: ScreenRect) async -> WindowStill? {
        let shown = WindowServer.bounds(of: id).flatMap { $0.width > 1 && $0.height > 1 ? $0 : nil } ?? frame
        guard isAvailable, shown.width > 1, shown.height > 1 else { return nil }
        // ScreenCaptureKit can stall (a re-approval prompt, right after wake): never wait more
        // than 400 ms; a late picture is dropped and the window simply jumps.
        let image: CGImage? = await withCheckedContinuation { continuation in
            let race = FirstWins(continuation)
            Task { @MainActor in race.finish(await self.capture(id, frame: shown)) }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                race.finish(nil)
            }
        }
        return image.map { WindowStill(image: $0, frame: shown) }
    }

    private func capture(_ id: CGWindowID, frame: ScreenRect) async -> CGImage? {
        do {
            guard let window = try await ShareableContent.window(id) else { return nil }
            let scale = backingScale(for: frame)
            let full = (width: frame.width * scale, height: frame.height * scale)
            let cut = min(1, Self.maxSide / max(full.width, full.height), (Self.maxPixels / (full.width * full.height)).squareRoot())
            let ratio = scale * cut   // pixels per point
            let config = SCStreamConfiguration()
            config.width = max(Int((frame.width * ratio).rounded()), 1)
            config.height = max(Int((frame.height * ratio).rounded()), 1)
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            // Off the main thread: the event taps share its run loop (a 6 Mpx redraw is input lag).
            let radius = Self.cornerRadius * ratio
            return await Task.detached(priority: .userInitiated) { Self.roundedCorners(image, radius: radius) }.value
        } catch {
            Log.tabs.debug("snapshot failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// The still with transparent rounded corners (windows are round). A capture that already
    /// comes with transparent corners is kept as it is (its corners are the window's own); one
    /// with square corners gets `radius` cut in, so no rectangular corner shows while it flows.
    /// Falls back to the plain still.
    nonisolated static func roundedCorners(_ image: CGImage, radius: Double) -> CGImage {
        let width = image.width, height = image.height
        guard width > 2, height > 2,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(image, in: rect)
        if let data = context.data {
            let bytes = data.assumingMemoryBound(to: UInt8.self), row = context.bytesPerRow
            let corners = [(0, 0), (width - 1, 0), (0, height - 1), (width - 1, height - 1)]
            if corners.allSatisfy({ bytes[$0.1 * row + $0.0 * 4 + 3] == 0 }) { return image }
        }
        let r = min(radius, Double(min(width, height)) / 2)
        context.clear(rect)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil))
        context.clip()
        context.draw(image, in: rect)
        return context.makeImage() ?? image
    }

    /// The still to keep while its window waits behind its tab: no larger than it will be shown
    /// coming out (`size` at the backing scale of `frame`'s screen), so a picture kept per tab
    /// costs a few MB, not tens. Kept as it is when that saves little. Drawn off the main thread.
    func keepable(_ still: WindowStill, showingAt size: ScreenSize, on frame: ScreenRect) async -> WindowStill {
        let scale = backingScale(for: frame)
        let image = still.image
        let shrunk = await Task.detached(priority: .utility) {
            Self.shrunk(image, to: ScreenSize(width: size.width * scale, height: size.height * scale))
        }.value
        return shrunk.map { WindowStill(image: $0, frame: still.frame, taken: still.taken) } ?? still
    }

    /// `image` cut to at most `pixels` (whole pixels per side); nil when that saves little.
    nonisolated static func shrunk(_ image: CGImage, to pixels: ScreenSize) -> CGImage? {
        let width = min(Double(image.width), pixels.width.rounded())
        let height = min(Double(image.height), pixels.height.rounded())
        guard width * height < Double(image.width * image.height) * 0.7, width >= 2, height >= 2,
              let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// All stills kept behind tabs together stay under this (D3: memory only). Over it, the
    /// oldest kept picture is dropped; that window simply jumps out of its tab once.
    static let keptBudget = 120_000_000

    private func backingScale(for frame: ScreenRect) -> Double {
        let rect = Coordinates.flipped(frame, primaryHeight: Screens.primaryHeight).cgRect
        let screen = NSScreen.screens.max { lhs, rhs in
            lhs.frame.intersection(rect).width * lhs.frame.intersection(rect).height
                < rhs.frame.intersection(rect).width * rhs.frame.intersection(rect).height
        }
        return Double(screen?.backingScaleFactor ?? 2)
    }

    // MARK: Genie

    /// Pours `still` into its tab (`intoTab`) or out of it. Into the tab the picture stands directly
    /// above its window in the stack, so windows in front of it stay in front; out of the tab it
    /// is above all. The picture is shown whole at the
    /// window's end (one layer, pixel for pixel like the window) and cut into strips only while it
    /// flows. It casts a window's shadow, full at the window's end and gone as it narrows toward
    /// the tab, so the swap with the real window shows no shadow change. Into the tab the window
    /// leaves (`move`) once the picture has been on screen for two refreshes, and the motion starts
    /// when that call returns. Out of the tab the real window is handed over (`move`: placed, raised,
    /// activated) UNDER the picture in the motion's last quarter, when it nearly covers the window
    /// (`GenieWarp.handoverStart`); the wait until the window server shows it and the app has drawn
    /// it runs during the motion's tail, and the picture fades (`handoverFade`) only when all that
    /// is done. `active`: the window is (or becomes) the active one (the larger shadow). `presized`:
    /// the window already took its out size while it waited hidden (its app had the whole funnel
    /// to draw). `stillWanted`: false once a newer move took over (the handover stops waiting).
    /// Returns where the window landed (out of the tab), nil otherwise.
    @discardableResult
    func genie(_ still: WindowStill, window: ScreenRect, tab: ScreenRect, side: ShelfSide, intoTab: Bool, active: Bool,
               duration: TimeInterval = 0.35, id: CGWindowID? = nil, presized: Bool = false,
               stillWanted: @escaping @MainActor () -> Bool = { true },
               move: @escaping @MainActor () async -> Void) async -> ScreenRect? {
        // Reduce Motion: no genie, the window just jumps.
        if Motion.reduceMotion {
            await move()
            return nil
        }
        let image = still.image
        let area = panelFrame(covering: window, tab, margin: Self.shadowMargin)
        // Maintainer, 2026-11-12: into the tab the picture sits right above the real window (not above
        // all), so a window that came in front of it (focus handed back, a click) stays in front.
        let stacked = intoTab && id != nil
        let panel = makePanel(frame: area, level: stacked ? .normal : Self.animationLevel)
        let scale = CGFloat(backingScale(for: window))
        let count = Self.stripCount
        let host = panel.contentView!.layer!
        host.contentsScale = scale

        // Two shadows that follow the picture's own shape (its alpha: the rounded corners, the
        // funnel): the soft one of a window, and the thin dark edge around it.
        let shadow = Self.shadow(active: active)
        let soft = CALayer(), edge = CALayer()
        for (layer, parent) in [(soft, host), (edge, soft)] {
            layer.frame = CGRect(origin: .zero, size: area.size)
            layer.contentsScale = scale
            layer.shadowColor = CGColor(gray: 0, alpha: 1)
            parent.addSublayer(layer)
        }
        soft.shadowRadius = shadow.radius
        soft.shadowOffset = CGSize(width: 0, height: -shadow.drop)
        edge.shadowRadius = 1.5
        edge.shadowOffset = CGSize(width: 0, height: -0.5)
        func picture(_ layer: CALayer) {
            layer.contents = image
            layer.contentsGravity = .resize
            layer.contentsScale = scale
            layer.magnificationFilter = .linear
            layer.minificationFilter = .trilinear
            edge.addSublayer(layer)
        }
        // At the window's end: the whole still, pixel for pixel (no strip seams, no stretch).
        let whole = CALayer()
        picture(whole)
        var layers: [CALayer] = []
        for _ in 0..<count {
            let strip = CALayer()
            picture(strip)
            layers.append(strip)
        }

        // Set once the real window is under the picture and casts its own shadow: `apply` then
        // leaves the shadow alone (it is fading out on its own).
        var shadowHandedOver = false
        func local(_ rect: ScreenRect) -> CGRect {
            Coordinates.flipped(rect, primaryHeight: Screens.primaryHeight).cgRect.offsetBy(dx: -area.minX, dy: -area.minY)
        }
        func apply(_ progress: Double, window: ScreenRect = window, animated: Bool = false) {
            CATransaction.begin()
            CATransaction.setDisableActions(!animated)
            let atWindow = progress <= 0
            whole.isHidden = !atWindow
            for layer in layers { layer.isHidden = atWindow }
            if atWindow {
                whole.frame = local(window)
            } else {
                let frames = GenieWarp.strips(window: window, tab: tab, side: side, count: count, progress: progress)
                let share = 1 / Double(count)
                for (index, (layer, frame)) in zip(layers, frames).enumerated() {
                    var rect = local(frame)
                    // A hair of overlap, so no seam shows between strips; the strip shows that much
                    // more of the picture, so its content is not stretched.
                    let overlap: CGFloat = index < count - 1 && rect.width > 0 ? 0.5 : 0
                    let extra = rect.width > 0 ? share * Double(overlap / rect.width) : 0
                    layer.contentsRect = CGRect(x: Double(index) * share, y: 0,
                                                width: min(share + extra, 1 - Double(index) * share), height: 1)
                    rect.size.width += overlap
                    layer.frame = rect
                }
            }
            // The shadow is the window's: full at its end, gone once it narrows toward the tab.
            if !shadowHandedOver {
                let present = Self.shadowPresence(progress)
                soft.shadowOpacity = Float(shadow.opacity * present)
                edge.shadowOpacity = Float(Self.edgeOpacity * present)
            }
            CATransaction.commit()
        }

        let timingBegan = CACurrentMediaTime()
        apply(intoTab ? 0 : 1)
        if stacked, let id {
            panel.order(.above, relativeTo: Int(id))
        } else {
            panel.orderFrontRegardless()
        }
        CATransaction.flush()
        var parkMs = 0
        if intoTab {
            // The window leaves only once the picture is really on screen over it (two refreshes of
            // the real display), so nothing flashes. The motion starts only after the park call
            // returns, never alongside it: the spring is front-loaded, so the strips nearest the tab
            // move away in the first frame, and anything the window server still showed of the real
            // window would be exposed next to a shrinking picture.
            await Refresh.wait(2, on: panel)
            if stacked, let id {
                // Self-check while the real window is still on screen: if the picture is not
                // directly above it, fall back to above all.
                let reason = orderProblem(panel: panel, window: id)
                if let reason {
                    panel.level = Self.animationLevel
                    panel.orderFrontRegardless()
                    CATransaction.flush()
                    await Refresh.wait(1, on: panel)
                    Log.tabs.notice("genie order: window \(id, privacy: .public) picture in front of all (failed: \(reason, privacy: .public))")
                } else {
                    Log.tabs.notice("genie order: window \(id, privacy: .public) picture just above it (ok)")
                }
            }
            let parking = CACurrentMediaTime()
            await move()
            parkMs = Int((CACurrentMediaTime() - parking) * 1000)
        }
        let pictureMs = Int((CACurrentMediaTime() - timingBegan) * 1000) - parkMs

        // Eased by a spring without overshoot: a quick start and a long, soft landing (maintainer,
        // 2026-11-10: linear time with only the strips' own easing felt like snapping in and out).
        let spring = Spring.smooth
        let driver = SpringDriver()
        // Out of the tab: when the real window is put under the picture (seconds into the motion).
        let arriveAt = intoTab ? 0 : GenieWarp.handoverStart(
            window: window, tab: tab, side: side, count: count, duration: duration,
            tolerance: Self.handoverTolerance, lead: Self.handoverLead, eased: { spring.normalized($0, over: duration) })
        let handover = Handover()
        defer { handover.probe?.cancel() }
        /// The arrival: the real window goes to its place under the picture, the window server shows
        /// it there, the app draws it. Runs once, from the motion's tail (or just after it).
        func startArrival() {
            guard handover.task == nil else { return }
            handover.task = Task { @MainActor in
                let began = CACurrentMediaTime()
                // The redraw probe finds the window while it moves and settles (its lookup counts
                // against the handover's limit too, `waitUntilDrawn`).
                handover.probe = self.isAvailable ? id.map { id in Task { @MainActor in await WindowProbe.make(id) } } : nil
                await move()
                let moved = CACurrentMediaTime()
                var at = window
                var drawn = "no window"
                var settled = moved
                if let id {
                    at = await self.settle(id, at: window)
                    settled = CACurrentMediaTime()
                    // The real window is under the picture and casts its own shadow.
                    shadowHandedOver = true
                    CATransaction.begin()
                    CATransaction.setAnimationDuration(0.1)
                    soft.shadowOpacity = 0
                    edge.shadowOpacity = 0
                    CATransaction.commit()
                    // Its content: wait until the app has drawn it there (at most 450 ms in all).
                    drawn = await self.waitUntilDrawn(handover.probe, size: at.size, resizedAt: began, presized: presized,
                                                      reference: image, stillWanted: stillWanted)
                } else {
                    await Refresh.wait(3, on: panel)
                }
                let finished = CACurrentMediaTime()
                return Arrival(at: at, drawn: drawn, began: began, finished: finished,
                               arriveMs: Int((moved - began) * 1000), settleMs: Int((settled - moved) * 1000),
                               drawnMs: Int((finished - settled) * 1000))
            }
        }

        Log.tabs.notice("genie start: window \(id ?? 0, privacy: .public), \(intoTab ? "into tab" : "out of tab", privacy: .public), \(duration, format: .fixed(precision: 2), privacy: .public) s")
        let motionBegan = CACurrentMediaTime()
        let genieTimedOut = await withCompletion(timeout: duration + 0.5) { done in
            driver.run(on: panel, duration: max(duration, 0.01), step: { elapsed in
                let eased = spring.normalized(elapsed, over: duration)
                apply(intoTab ? eased : 1 - eased)
                if !intoTab {
                    if handover.firstTick == nil { handover.firstTick = CACurrentMediaTime() }
                    if elapsed >= arriveAt { startArrival() }
                }
            }, completion: done)
        }
        let motionEnded = CACurrentMediaTime()
        Log.tabs.notice("genie end: window \(id ?? 0, privacy: .public), timed out \(genieTimedOut, privacy: .public), frames \(driver.frameCount, privacy: .public), longest gap \(driver.longestFrameGap * 1000, format: .fixed(precision: 1), privacy: .public) ms")
        driver.cancel()
        apply(intoTab ? 1 : 0)
        var landed: ScreenRect?
        if intoTab {
            Log.tabs.notice("genie timing: window \(id ?? 0, privacy: .public) into tab: picture on screen \(pictureMs, privacy: .public) ms, park \(parkMs, privacy: .public) ms, motion \(Int((motionEnded - motionBegan) * 1000), privacy: .public) ms")
        } else {
            // The handover finishes before the picture fades: the real window under the picture,
            // shown by the window server and drawn by its app, the picture following it if the app
            // chose another size. No correction is ever visible after the picture is gone.
            startArrival()   // the motion ended without starting it (no ticks, timed out)
            let arrival = await handover.task!.value
            let waited = max(arrival.finished - motionEnded, 0)
            let at = arrival.at
            if !Snapping.matches(at, window, tolerance: 1) {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.12)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
                apply(0, window: at, animated: true)
                CATransaction.commit()
                await sleep(0.12)
            }
            if !shadowHandedOver {
                shadowHandedOver = true
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.1)
                soft.shadowOpacity = 0
                edge.shadowOpacity = 0
                CATransaction.commit()
            }
            if id != nil { landed = at }
            Log.tabs.notice("handover: window \(id ?? 0, privacy: .public) in place after \(Int((arrival.finished - arrival.began) * 1000), privacy: .public) ms (\(arrival.drawn, privacy: .public)), asked \(Self.describe(window), privacy: .public), landed \(Self.describe(at), privacy: .public)")
            let fading = CACurrentMediaTime()
            await fade(panel, duration: Self.handoverFade)
            let first = handover.firstTick ?? motionBegan
            Log.tabs.notice("genie timing: window \(id ?? 0, privacy: .public) out of tab: arrive at \(Int((arrival.began - first) * 1000), privacy: .public) of \(Int((motionEnded - first) * 1000), privacy: .public) ms (planned \(Int(arriveAt * 1000), privacy: .public)), arrive \(arrival.arriveMs, privacy: .public) ms, settle \(arrival.settleMs, privacy: .public) ms, drawn \(arrival.drawnMs, privacy: .public) ms (\(arrival.drawn, privacy: .public)), waited after motion \(Int(waited * 1000), privacy: .public) ms, fade \(Int((CACurrentMediaTime() - fading) * 1000), privacy: .public) ms")
        }
        whole.contents = nil
        for layer in layers { layer.contents = nil }
        soft.removeFromSuperlayer()
        panel.orderOut(nil)
        return landed
    }

    /// Room around the picture for its shadow.
    static let shadowMargin: Double = 72
    static let edgeOpacity: Double = 0.28

    /// A macOS 26 window's shadow, roughly: larger for the active window.
    static func shadow(active: Bool) -> (radius: CGFloat, drop: CGFloat, opacity: Double) {
        active ? (radius: 22, drop: 14, opacity: 0.42) : (radius: 12, drop: 6, opacity: 0.26)
    }

    /// How much of the window's shadow the picture casts at `progress` (0 = the window's end):
    /// full there, gone by 45 % of the way to the tab.
    nonisolated static func shadowPresence(_ progress: Double) -> Double {
        GenieWarp.ease(1 - min(max(progress, 0), 0.45) / 0.45)
    }

    /// Waits until the real window shows its content drawn at its new size: tiny captures (memory
    /// only, dropped at once, D3) a refresh apart until two agree after its app had time to draw
    /// (it redrew meanwhile, or 120 ms passed since its resize), or one looks like the picture.
    /// `presized`: it took its size out of sight, and an app may not draw there: the first capture
    /// in sight only counts as drawn once two more agree with it (or it changed, then held).
    /// At most 450 ms from here, finding the window included (ScreenCaptureKit can stall: a
    /// re-approval prompt, right after wake); without a probe (no Screen Recording, window not
    /// found) two refreshes. Returns how it ended, for the log.
    private func waitUntilDrawn(_ finding: Task<WindowProbe?, Never>?, size: ScreenSize, resizedAt: CFTimeInterval,
                                presized: Bool, reference: CGImage, stillWanted: @MainActor () -> Bool) async -> String {
        let deadline = CACurrentMediaTime() + 0.45
        /// `work`, or nil once the deadline has come.
        func beforeDeadline<Value: Sendable>(_ work: @escaping @MainActor () async -> Value?) async -> Value? {
            let remaining = max(deadline - CACurrentMediaTime(), 0.016)
            return await withCheckedContinuation { continuation in
                let race = FirstWins(continuation)
                Task { @MainActor in race.finish(await work()) }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(Int(remaining * 1000)))
                    race.finish(nil)
                }
            }
        }
        guard let finding else {
            await frames(2)
            return "no probe"
        }
        guard let probe = await beforeDeadline({ await finding.value }) else {
            guard CACurrentMediaTime() < deadline else { return "probe late" }
            await frames(2)
            return "no probe"
        }
        let picture = await Task.detached(priority: .userInitiated) { WindowProbe.thumbnail(reference) }.value
        var previous: [UInt8]?
        var changed = false
        var agreeing = 0
        while CACurrentMediaTime() < deadline {
            guard stillWanted() else { return "overtaken" }
            guard let sample = await beforeDeadline({ await probe.sample(size: size) }) else { return "probe late" }
            if WindowProbe.difference(sample, picture) < 3 { return "like its picture" }
            if let previous {
                if WindowProbe.difference(sample, previous) < 1 {
                    agreeing += 1
                    if changed || (presized ? agreeing >= 2 : CACurrentMediaTime() - resizedAt > 0.12) { return "drawn" }
                } else {
                    changed = true
                    agreeing = 0
                }
            }
            previous = sample
            await frames(1)
        }
        return "limit"
    }

    // MARK: Highlight (without Screen Recording)

    func showHighlight(_ rect: ScreenRect) {
        let box = Coordinates.flipped(rect, primaryHeight: Screens.primaryHeight).cgRect.insetBy(dx: -3, dy: -3)
        let panel: NSPanel
        if let current = highlight {
            panel = current
        } else {
            panel = makePanel(frame: box, level: .floating)
            panel.hasShadow = false
            let border = CALayer()
            border.name = "border"
            border.borderWidth = 3
            // macOS 27 window corners (20 pt, MACOS.md fact 164), plus the 3 pt it stands outside the window.
            border.cornerRadius = 23
            border.cornerCurve = .continuous
            panel.contentView?.layer?.addSublayer(border)
            highlight = panel
        }
        panel.setFrame(box, display: false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let border = panel.contentView?.layer?.sublayers?.first(where: { $0.name == "border" }) {
            border.frame = CGRect(origin: .zero, size: box.size)
            border.borderColor = NSColor.controlAccentColor.cgColor
        }
        CATransaction.commit()
        panel.orderFrontRegardless()
    }

    /// One short pulse of the ring (about 6 % up and back), e.g. when a stack arms: a spring
    /// kicked from rest, so it swells once and settles. Not with Reduce Motion.
    func pulseHighlight() {
        guard !Motion.reduceMotion,
              let layer = highlight?.contentView?.layer?.sublayers?.first(where: { $0.name == "border" }) else { return }
        let spring = Spring.soft
        let pulse = spring.animation(keyPath: "transform.scale", from: 1.0, to: 1.0)
        pulse.initialVelocity = 2.5
        layer.add(pulse, forKey: "pulse")
    }

    func hideHighlight() {
        highlight?.orderOut(nil)
    }

    // MARK: Helpers

    /// A click-through, borderless overlay with a layer-backed content view.
    private func makePanel(frame: CGRect, level: NSWindow.Level) -> NSPanel {
        let panel = PicturePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = level
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        // It holds still pictures of other apps' windows (D3): never in screen sharing or
        // recordings.
        panel.sharingType = .none
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.backgroundColor = CGColor(gray: 0, alpha: 0)
        view.layer?.isOpaque = false
        panel.contentView = view
        return panel
    }

    /// Nil when `panel` stands directly above the window `id` on screen (only our own windows
    /// between), else a short reason.
    private func orderProblem(panel: NSPanel, window id: CGWindowID) -> String? {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return "no window list"
        }
        let list: [(id: Int, pid: Int32)] = info.compactMap {
            guard let number = ($0[kCGWindowNumber as String] as? NSNumber)?.intValue,
                  let pid = ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else { return nil }
            return (number, pid)
        }
        let own = ProcessInfo.processInfo.processIdentifier
        let mine = panel.windowNumber
        if WindowOrder.isJustAbove(mine, Int(id), in: list, ownPID: own) { return nil }
        if !list.contains(where: { $0.id == mine }) { return "picture not listed" }
        if !list.contains(where: { $0.id == Int(id) }) { return "window not listed" }
        return "other window between"
    }

    /// The panel frame (AppKit, whole points) covering both rects and `margin` around them.
    private func panelFrame(covering a: ScreenRect, _ b: ScreenRect, margin: Double = 0) -> CGRect {
        Coordinates.flipped(a.union(b), primaryHeight: Screens.primaryHeight).cgRect.insetBy(dx: -margin, dy: -margin).integral
    }

    /// About `count` screen refreshes (60 Hz), e.g. so an overlay is composited before anything moves under it.
    private func frames(_ count: Int) async {
        await sleep(Double(count) / 60)
    }

    private func sleep(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// Waits until the window server shows window `id` at `frame` (up to 0.4 s), then two more
    /// refreshes. Returns where it really is.
    private func settle(_ id: CGWindowID, at frame: ScreenRect) async -> ScreenRect {
        let deadline = CACurrentMediaTime() + 0.4
        var last = WindowServer.bounds(of: id)
        var stableSince = CACurrentMediaTime()
        while CACurrentMediaTime() < deadline {
            await frames(1)
            let now = WindowServer.bounds(of: id)
            if now != last { last = now; stableSince = CACurrentMediaTime() }
            guard let now else { continue }
            // At the asked frame, or (an app with its own size rules) unchanged for 80 ms after it moved.
            if Snapping.matches(now, frame, tolerance: 1) { break }
            if CACurrentMediaTime() - stableSince > 0.08, abs(now.minX - frame.minX) < 40, abs(now.minY - frame.minY) < 40 { break }
        }
        await frames(2)
        return WindowServer.bounds(of: id) ?? last ?? frame
    }

    /// Fades an overlay panel out and waits for it.
    private func fade(_ panel: NSPanel, duration: TimeInterval) async {
        guard !Motion.reduceMotion else { return }
        await withCompletion(timeout: duration + 0.2) { done in
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = duration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 0
            }, completionHandler: { MainActor.assumeIsolated { done() } })
        }
    }

    private static func describe(_ r: ScreenRect) -> String {
        "[\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height))]"
    }

    /// Waits for `start`'s `done` callback, or `timeout` as a safety net; resumes exactly once.
    /// Returns whether the timeout, not the animation, ended the wait.
    @discardableResult
    private func withCompletion(timeout: TimeInterval, _ start: (@escaping @MainActor () -> Void) -> Void) async -> Bool {
        await withCheckedContinuation { continuation in
            let once = FirstWins(continuation)
            start { once.finish(false) }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(Int(timeout * 1000)))
                once.finish(true)
            }
        }
    }
}

/// What the handover out of a tab does and how long each part took (see `WindowAnimator.genie`).
private struct Arrival {
    let at: ScreenRect
    let drawn: String
    let began: CFTimeInterval
    let finished: CFTimeInterval
    let arriveMs: Int, settleMs: Int, drawnMs: Int
}

/// State of one genie run that the display link's step closure and the arrival share.
@MainActor
private final class Handover {
    var task: Task<Arrival, Never>?
    var firstTick: CFTimeInterval?
    var probe: Task<WindowProbe?, Never>?
}

/// One still of a window and where the window server showed it when it was taken (and when, in
/// system uptime). Memory only (D3).
struct WindowStill {
    let image: CGImage
    let frame: ScreenRect
    var taken: Double = ProcessInfo.processInfo.systemUptime

    /// What it holds in memory.
    var bytes: Int { image.bytesPerRow * image.height }
}

/// Tiny captures of one real window (ScreenCaptureKit, the same single-window filter as the
/// stills), to see when its app has drawn it after a resize. Each is shrunk to a 48 × 36 grey
/// thumbnail at once and the capture dropped (D3: memory only, never kept).
@MainActor
final class WindowProbe {
    private let filter: SCContentFilter

    private init(filter: SCContentFilter) { self.filter = filter }

    static func make(_ id: CGWindowID) async -> WindowProbe? {
        guard let window = try? await ShareableContent.window(id) else { return nil }
        return WindowProbe(filter: SCContentFilter(desktopIndependentWindow: window))
    }

    /// A thumbnail of the window as it is drawn now; `size` gives its shape.
    func sample(size: ScreenSize) async -> [UInt8]? {
        let config = SCStreamConfiguration()
        config.width = 96
        config.height = max(Int((96 * size.height / max(size.width, 1)).rounded()), 1)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { return nil }
        return await Task.detached(priority: .userInitiated) { Self.thumbnail(image) }.value
    }

    nonisolated static let thumbWidth = 48, thumbHeight = 36

    nonisolated static func thumbnail(_ image: CGImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: thumbWidth * thumbHeight)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: thumbWidth, height: thumbHeight, bitsPerComponent: 8,
                                          bytesPerRow: thumbWidth, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: thumbWidth, height: thumbHeight))
        }
        return bytes
    }

    /// The mean difference of two thumbnails (0–255).
    nonisolated static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 255 }
        var sum = 0
        for index in a.indices { sum += abs(Int(a[index]) - Int(b[index])) }
        return Double(sum) / Double(a.count)
    }
}

/// Resumes a continuation with the first value it is given (a result or its timeout); later
/// ones are ignored.
@MainActor
final class FirstWins<Value> {
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) { self.continuation = continuation }

    func finish(_ value: sending Value) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: value)
    }
}
