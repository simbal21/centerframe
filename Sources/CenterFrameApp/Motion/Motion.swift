import AppKit
import QuartzCore

/// Motion and feel in one place: spring numbers, durations, Reduce Motion, haptics, and a small
/// display-link driver for things that Core Animation cannot spring (panel frames).
enum Motion {
    /// Short fade for pure opacity changes and for Reduce Motion crossfades.
    static let fade: TimeInterval = 0.15

    /// Window levels: pictures of windows that flow into or out of a tab (Genie funnel)
    /// sit below the tab panels, so a picture goes under its tab and never covers it. Out of a tab
    /// the picture is above all windows; into a tab it starts at `.normal` directly above its
    /// window and uses this level only as a fallback (maintainer, 2026-11-12).
    static let pictureLevel = NSWindow.Level.floating
    static let tabLevel = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)

    /// System setting "Reduce motion": no slides, scales or genie, only fades or jumps.
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// One tick of a light tap, for arming and snapping. Never call it while a state just stays.
    static func haptic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}

/// A damped spring from 0 to 1 with no initial velocity. `response` is the period of the
/// undamped motion, `dampingFraction` 1 is no overshoot, 0.8 a slight one.
struct Spring: Sendable {
    let response: Double
    let dampingFraction: Double

    /// Tabs, the drop box: a slight overshoot.
    static let soft = Spring(response: 0.35, dampingFraction: 0.8)
    /// Snapshots that must not leave their overlay: no overshoot.
    static let smooth = Spring(response: 0.35, dampingFraction: 1)

    var omega: Double { 2 * .pi / response }

    /// When the motion is within half a percent of rest.
    var settlingDuration: TimeInterval {
        min(max(log(200) / (dampingFraction * omega), 0.3), 0.5)
    }

    /// 0 → 1 (overshooting a little when under-damped) at time `t` seconds.
    func progress(_ t: Double) -> Double {
        guard t > 0 else { return 0 }
        let w = omega, z = dampingFraction
        if z >= 1 { return 1 - (1 + w * t) * exp(-w * t) }
        let wd = w * (1 - z * z).squareRoot()
        return 1 - exp(-z * w * t) * (cos(wd * t) + (z * w / wd) * sin(wd * t))
    }

    /// `progress` stretched so it lands exactly on 1 at `duration` (for drivers with a fixed run).
    func normalized(_ t: Double, over duration: Double) -> Double {
        let end = progress(duration)
        return end > 0 ? progress(t) / end : 1
    }

    /// One gentle bump that returns to 0, `peak` high (a spring kicked from rest).
    func bump(_ t: Double, peak: Double) -> Double {
        guard t > 0 else { return 0 }
        let w = omega, z = min(dampingFraction, 0.99)
        let wd = w * (1 - z * z).squareRoot()
        let tp = atan(wd / (z * w)) / wd
        let top = exp(-z * w * tp) * sin(wd * tp)
        return peak * exp(-z * w * t) * sin(wd * t) / top
    }

    /// A CASpringAnimation with this spring's feel.
    func animation(keyPath: String, from: Any?, to: Any?) -> CASpringAnimation {
        let k = omega * omega
        let animation = CASpringAnimation(keyPath: keyPath)
        animation.mass = 1
        animation.stiffness = k
        animation.damping = 2 * dampingFraction * k.squareRoot()
        animation.fromValue = from
        animation.toValue = to
        animation.duration = animation.settlingDuration
        return animation
    }
}

/// Runs a closure once per screen refresh for a fixed time, then stops. The display link only
/// exists while something moves.
@MainActor
final class SpringDriver: NSObject {
    private var link: CADisplayLink?
    private var startTime: CFTimeInterval?
    private var duration: TimeInterval = 0
    private var step: ((Double) -> Void)?
    private var completion: (() -> Void)?

    var isRunning: Bool { link != nil }

    /// Frame stats of the last run (reset by `run`, kept by `cancel`): ticks, and the longest
    /// gap between two consecutive ticks in seconds.
    private(set) var frameCount = 0
    private(set) var longestFrameGap: TimeInterval = 0
    private var lastTick: CFTimeInterval?

    /// `step` gets the elapsed time; the last call has `elapsed == duration`.
    /// The link comes from a screen, not the window: macOS never calls a window's link while the
    /// window is on no display, which left tabs that slide in from past the edge stuck there.
    func run(on window: NSWindow, toward target: CGRect? = nil, duration: TimeInterval, step: @escaping (Double) -> Void, completion: (() -> Void)? = nil) {
        cancel()
        self.duration = duration
        self.step = step
        self.completion = completion
        startTime = nil
        frameCount = 0
        longestFrameGap = 0
        lastTick = nil
        let screen = target.flatMap { rect in NSScreen.screens.first { $0.frame.intersects(rect) } }
            ?? window.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else {
            // No display at all: finish at once.
            step(duration)
            let done = completion
            cancel()
            done?()
            return
        }
        let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func cancel() {
        link?.invalidate()
        link = nil
        step = nil
        completion = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        // targetTimestamp is when this frame will be on screen, so the motion matches what is seen.
        let shown = link.targetTimestamp
        if let last = lastTick { longestFrameGap = max(longestFrameGap, link.timestamp - last) }
        lastTick = link.timestamp
        frameCount += 1
        let start = startTime ?? shown
        startTime = start
        let elapsed = min(max(shown - start, 0), duration)
        step?(elapsed)
        if elapsed >= duration {
            let done = completion
            cancel()
            done?()
        }
    }
}

/// Waits for real screen refreshes (a display link of the screen a window is on), not a sleep that
/// assumes 60 Hz: so an overlay is composited before anything moves under it.
enum Refresh {
    /// Returns after `count` refreshes of `window`'s screen, or at once without a screen; a safety
    /// timeout means it never hangs (a link may not tick, MACOS.md fact 83).
    @MainActor
    static func wait(_ count: Int, on window: NSWindow) async {
        guard count > 0, let screen = window.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let once = FirstWins(continuation)
            let ticker = RefreshTicker(remaining: count) { once.finish(()) }
            ticker.start(on: screen)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(Int((Double(count) / 60 + 0.05) * 1000)))
                ticker.stop()
                once.finish(())
            }
        }
    }
}

@MainActor
private final class RefreshTicker: NSObject {
    private var link: CADisplayLink?
    private var remaining: Int
    private var done: (() -> Void)?

    init(remaining: Int, done: @escaping () -> Void) {
        self.remaining = remaining
        self.done = done
    }

    func start(on screen: NSScreen) {
        let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        done = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        remaining -= 1
        guard remaining <= 0 else { return }
        let finish = done
        stop()
        finish?()
    }
}

/// Moves a panel's frame with a spring. A jump when Reduce Motion is on or the panel is not
/// on screen. A new move starts from where the panel is now.
@MainActor
final class FrameMotion {
    private let driver = SpringDriver()
    private var pending: (window: NSWindow, target: CGRect)?
    private var generation = 0

    /// Stops the glide and puts the window where it was going, so it is never left halfway.
    func cancel() {
        driver.cancel()
        if let (window, target) = pending { window.setFrame(target, display: true) }
        pending = nil
    }

    func move(_ window: NSWindow, to target: CGRect, spring: Spring = .soft) {
        driver.cancel()
        pending = nil
        let from = window.frame
        guard from != target else { return }
        guard !Motion.reduceMotion, window.isVisible else {
            window.setFrame(target, display: true)
            return
        }
        let duration = spring.settlingDuration
        pending = (window, target)
        driver.run(on: window, toward: target, duration: duration, step: { [weak self, weak window] t in
            guard let window else { return }
            if t >= duration { self?.pending = nil }
            let p = t >= duration ? 1 : spring.progress(t)
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * p }
            let frame = t >= duration ? target : CGRect(x: mix(from.minX, target.minX), y: mix(from.minY, target.minY),
                                                        width: mix(from.width, target.width), height: mix(from.height, target.height))
            // Only moving: the window server slides what is drawn already.
            if from.size == target.size { window.setFrameOrigin(frame.origin) } else { window.setFrame(frame, display: true) }
        })
        // Never left halfway: if the spring didn't finish in time, the panel jumps to its target.
        generation += 1
        let mine = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.3) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == mine, let (late, target) = self.pending, late.frame != target else { return }
                self.driver.cancel()
                late.setFrame(target, display: true)
                self.pending = nil
                Log.tabs.notice("motion: spring didn't finish, panel put at its target")
            }
        }
    }
}
