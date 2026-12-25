import AppKit
import CenterFrameCore

/// A pinned tab dragged up or down carries its window along, and pushes the lane's other pinned
/// windows along where it meets them (SPEC §7 "Pinned"; where each stands is
/// `ShelfController.pinnedDragPreview`). Every window that moves during the drag is carried:
/// - With Screen Recording its still (D3: memory only, for this drag) follows at the display's
///   own pace, while the real window waits out of sight in its display's hiding corner at its own
///   size (so nothing redraws and no app is asked to move on every frame). On release each picture
///   glides to where its window belongs, the real window is placed under it once, and the
///   picture fades once the window server shows it there (the genie's handover, fact 81).
/// - Without it, or until the still is there, the real window itself moves, at most 30 times a
///   second each.
/// Layouts leave a carried window alone (`StripState.carried`). Every carry has its own token: a
/// new drag during the previous one's landing waits for that landing before it moves the window,
/// and a late step of an earlier carry never touches a later one (`ShelfController.carries`). A
/// carry ended from outside (put back, ⇧F3, focus mode off, its window gone, quitting) moves the
/// window no more. Each window stays behind its tab in the record the whole time, so quitting or
/// the watchdog bring it back like any (D7).
@MainActor
final class PinnedCarry {
    private let shelves: ShelfController
    private struct Carry {
        let id: CGWindowID
        let key: ShelfKey
        let ref: WindowRef
        let token: Int
        /// Where the window stood when its carry began, and where it is heading now.
        let start: ScreenRect
        var target: ScreenRect
        var picture: NSPanel?
        /// The previous carry's landing is over: this one may move the window.
        var ready = false
    }
    private var carries: [CGWindowID: Carry] = [:]
    private var lastToken = 0
    /// Per window, the last landing under way, its token, and where it puts the window.
    private var landings: [CGWindowID: (task: Task<Void, Never>, token: Int, frame: ScreenRect)] = [:]
    /// Accessibility moves under way, when each window last started one, and pending trailing moves.
    private var moving: Set<CGWindowID> = []
    private var lastMove: [CGWindowID: CFTimeInterval] = [:]
    private var trailing: Set<CGWindowID> = []
    private var watching = false
    /// The picture of a pinned window taken when the mouse went down on its tab, for the drag that
    /// may follow (memory only, D3): the drag then needs no wait for one.
    private var prepared: [CGWindowID: (still: WindowStill, frame: ScreenRect, at: CFTimeInterval)] = [:]
    private static let preparedLife: CFTimeInterval = 2
    /// At most this often a real window is moved while it follows (Accessibility moves are
    /// messages to its app; more only queue up).
    private static let moveInterval: CFTimeInterval = 1.0 / 30

    init(shelves: ShelfController) {
        self.shelves = shelves
        shelves.onCarryStopped = { [weak self] window in self?.stopped(window) }
    }

    /// The mouse went down on the pinned tab of `id`: takes its window's picture now, so the drag
    /// starts without waiting for it.
    func prepare(_ id: CGWindowID) {
        prepared = prepared.filter { CACurrentMediaTime() - $0.value.at <= Self.preparedLife }
        guard carries[id] == nil, let frame = shelves.outFrame(of: id), let animator = shelves.animator, animator.isAvailable else { return }
        Task { [weak self] in
            guard let still = await animator.snapshot(of: id, frame: frame) else { return }
            let at = CACurrentMediaTime()
            self?.prepared[id] = (still, frame, at)
            try? await Task.sleep(for: .seconds(Self.preparedLife))
            if self?.prepared[id]?.at == at { self?.prepared[id] = nil }
        }
    }

    /// Whether a drag carries any window right now.
    var isCarrying: Bool { !carries.isEmpty }

    /// Where the drag puts the pinned windows of `key` now (`targets`; `starts`: where they stood
    /// when it began). A window's carry begins once it has to move (the dragged one at once).
    func follow(_ key: ShelfKey, dragged: CGWindowID, targets: [CGWindowID: ScreenRect], starts: [CGWindowID: ScreenRect]) {
        for (id, target) in targets {
            if carries[id] == nil {
                // Pushed only once it really moves up or down.
                guard let start = starts[id], id == dragged || abs(target.minY - start.minY) >= 0.5,
                      begin(id, key: key, start: start) else { continue }
            }
            guard let carry = carries[id] else { continue }
            // Its place from the lane, at the size it really has (its picture never stretches).
            let place = ScreenRect(origin: target.origin, size: carry.start.size)
            carries[id]?.target = place
            if let picture = carry.picture {
                picture.setFrame(Self.panelFrame(place), display: true)
            } else {
                moveRealWindow(id)
            }
        }
    }

    /// Let go: every carried window lands where `targets` says (else where it was heading).
    func finish(_ targets: [CGWindowID: ScreenRect]) {
        let all = carries
        carries = [:]
        for (id, carry) in all {
            land(carry, at: targets[id].map { ScreenRect(origin: $0.origin, size: carry.start.size) } ?? carry.target)
        }
    }

    /// The dragged tab was torn out (its window is given back where it was let go): its picture
    /// goes and it is not moved here; the windows it pushed go back where they stood.
    func cancel(_ dragged: CGWindowID) {
        prepared = [:]
        let all = carries
        carries = [:]
        for (id, carry) in all {
            if id == dragged {
                carry.picture?.orderOut(nil)
                shelves.endCarry(carry.key, id, token: carry.token, at: nil)
            } else {
                land(carry, at: carry.start)
            }
        }
    }

    // MARK: Inside

    private func begin(_ id: CGWindowID, key: ShelfKey, start given: ScreenRect) -> Bool {
        lastToken += 1
        let token = lastToken
        var taken = prepared.removeValue(forKey: id).flatMap { found in
            CACurrentMediaTime() - found.at <= Self.preparedLife && Snapping.matches(found.frame, given, tolerance: 1) ? found.still : nil
        }
        guard let ref = shelves.windows.ref(of: id), let display = shelves.display(withKey: key.display),
              shelves.beginCarry(key, id, token: token) else { return false }
        // Where the window really stands: where a landing still under way puts it, else where
        // the lane had it; never the window server's frame (it may be in the hiding corner).
        let previous = landings[id]
        let start = previous?.frame ?? given
        carries[id] = Carry(id: id, key: key, ref: ref, token: token, start: start, target: start)
        Log.tabs.notice("window \(id, privacy: .public) carried by a pinned tab's drag")
        watchForLostRelease()
        Task { [weak self] in
            await previous?.task.value
            guard let self, self.carries[id]?.token == token else { return }
            self.carries[id]?.ready = true
            guard let animator = self.shelves.animator, animator.isAvailable else {
                self.moveRealWindow(id)
                return
            }
            // The picture taken at the mouse-down, when it is fresh and the window has not moved since.
            if taken == nil { taken = await animator.snapshot(of: id, frame: start) }
            guard let still = taken,
                  self.carries[id]?.token == token, self.carries[id]?.picture == nil, let target = self.carries[id]?.target else {
                self.moveRealWindow(id)
                return
            }
            self.carries[id]?.picture = Self.makePicture(still, at: target)
            // The real window waits out of sight at its size, under nothing: only the picture moves now.
            while self.moving.contains(id) { try? await Task.sleep(for: .milliseconds(8)) }
            guard self.carries[id]?.token == token, self.shelves.carries(key, id, token: token) else { return }
            let corner = HidingSpot.cornerFrame(display: display.frame, size: start.size)
            self.moving.insert(id)
            await self.shelves.worker.park(ref, at: corner)
            self.moving.remove(id)
        }
        return true
    }

    /// The shelf ended the carry of `window` (`ShelfController.stopCarry`): the picture goes and
    /// nothing more is moved. A landing under way sees it too (`carries`).
    private func stopped(_ window: CGWindowID) {
        guard let carry = carries.removeValue(forKey: window) else { return }
        carry.picture?.orderOut(nil)
        Log.tabs.notice("carry of window \(window, privacy: .public) ended by the shelf")
    }

    private func land(_ carry: Carry, at final: ScreenRect) {
        let id = carry.id
        let previous = landings[id]
        let task = Task { [weak self] in
            await previous?.task.value
            guard let self else { return }
            while self.moving.contains(id) { try? await Task.sleep(for: .milliseconds(8)) }
            // Still this carry's window to place: not ended from outside; a newer drag of the same
            // window took over (it waits for this landing and starts from here).
            let current = {
                self.shelves.carries(carry.key, id, token: carry.token)
                    || (self.carries[id].map { self.shelves.carries(carry.key, id, token: $0.token) } ?? false)
            }
            if let picture = carry.picture {
                // The picture glides there (unless it is there already); the window is placed under it once.
                let goal = Self.panelFrame(final)
                if !Self.isThere(picture.frame, goal) {
                    let glide = FrameMotion()
                    glide.move(picture, to: goal, spring: .smooth)
                    try? await Task.sleep(for: .milliseconds(Int(Spring.smooth.settlingDuration * 1000)))
                    glide.cancel()
                }
                if current() {
                    await self.shelves.worker.setFrame(carry.ref, to: final)
                    await Self.waitUntilShown(id, at: final)
                }
                await Self.fadeOut(picture)
            } else if current() {
                await self.shelves.worker.setFrame(carry.ref, to: final)
            }
            self.shelves.endCarry(carry.key, id, token: carry.token, at: final)
            if self.landings[id]?.token == carry.token { self.landings[id] = nil }
        }
        landings[id] = (task, carry.token, final)
    }

    /// Moves the real window to its latest target, at most `moveInterval` apart, one move at a
    /// time, only once the previous landing is over and while this carry still runs.
    private func moveRealWindow(_ id: CGWindowID) {
        guard let carry = carries[id], carry.ready, carry.picture == nil, !moving.contains(id) else { return }
        let wait = (lastMove[id] ?? 0) + Self.moveInterval - CACurrentMediaTime()
        guard wait <= 0 else {
            guard trailing.insert(id).inserted else { return }
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(wait * 1000) + 1))
                self?.trailing.remove(id)
                self?.moveRealWindow(id)
            }
            return
        }
        guard shelves.carries(carry.key, id, token: carry.token) else { return }
        moving.insert(id)
        lastMove[id] = CACurrentMediaTime()
        let target = carry.target
        Task { [weak self] in
            guard let self else { return }
            await self.shelves.worker.setFrame(carry.ref, to: target)
            self.moving.remove(id)
            if self.carries[id]?.token == carry.token, self.carries[id]?.target != target { self.moveRealWindow(id) }
        }
    }

    /// A release the tab never saw (its panel went meanwhile): once no button is held, every
    /// carried window lands where it is heading.
    private func watchForLostRelease() {
        guard !watching else { return }
        watching = true
        Task { [weak self] in
            while true {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                guard !self.carries.isEmpty else {
                    self.watching = false
                    return
                }
                if NSEvent.pressedMouseButtons & 1 == 0 {
                    Log.tabs.notice("carry: no release seen; \(self.carries.count, privacy: .public) window(s) land where they were heading")
                    self.finish([:])
                    self.watching = false
                    return
                }
            }
        }
    }

    /// Whether a picture's frame is within 1 pt of `goal`: no glide is needed.
    private static func isThere(_ frame: CGRect, _ goal: CGRect) -> Bool {
        abs(frame.minX - goal.minX) <= 1 && abs(frame.minY - goal.minY) <= 1
            && abs(frame.width - goal.width) <= 1 && abs(frame.height - goal.height) <= 1
    }

    private static func panelFrame(_ window: ScreenRect) -> CGRect {
        let margin = WindowAnimator.shadowMargin
        return Coordinates.flipped(window, primaryHeight: Screens.primaryHeight).cgRect.insetBy(dx: -margin, dy: -margin).integral
    }

    /// The window's still in a click-through panel above the windows and below the tabs, with
    /// the active window's shadow (the genie's numbers, fact 138). Never in screen sharing.
    private static func makePicture(_ still: WindowStill, at frame: ScreenRect) -> NSPanel {
        let area = panelFrame(frame)
        let panel = PicturePanel(contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = Motion.pictureLevel
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.sharingType = .none
        let view = NSView(frame: CGRect(origin: .zero, size: area.size))
        view.wantsLayer = true
        panel.contentView = view
        let scale = NSScreen.screens.first { $0.frame.intersects(area) }?.backingScaleFactor ?? 2
        let shadow = WindowAnimator.shadow(active: true)
        let soft = CALayer(), edge = CALayer(), picture = CALayer()
        for (layer, parent) in [(soft, view.layer!), (edge, soft)] {
            layer.frame = CGRect(origin: .zero, size: area.size)
            layer.contentsScale = scale
            layer.shadowColor = CGColor(gray: 0, alpha: 1)
            parent.addSublayer(layer)
        }
        soft.shadowRadius = shadow.radius
        soft.shadowOffset = CGSize(width: 0, height: -shadow.drop)
        soft.shadowOpacity = Float(shadow.opacity)
        edge.shadowRadius = 1.5
        edge.shadowOffset = CGSize(width: 0, height: -0.5)
        edge.shadowOpacity = Float(WindowAnimator.edgeOpacity)
        let margin = CGFloat(WindowAnimator.shadowMargin)
        picture.frame = CGRect(x: margin, y: margin, width: area.width - 2 * margin, height: area.height - 2 * margin)
        picture.contents = still.image
        picture.contentsGravity = .resize
        picture.contentsScale = scale
        edge.addSublayer(picture)
        panel.orderFrontRegardless()
        return panel
    }

    /// Until the window server shows the window at `frame` (at most 0.4 s), then two refreshes.
    private static func waitUntilShown(_ id: CGWindowID, at frame: ScreenRect) async {
        let deadline = CACurrentMediaTime() + 0.4
        while CACurrentMediaTime() < deadline {
            if let now = WindowServer.bounds(of: id), Snapping.matches(now, frame, tolerance: 1) { break }
            try? await Task.sleep(for: .milliseconds(16))
        }
        try? await Task.sleep(for: .milliseconds(33))
    }

    private static func fadeOut(_ panel: NSPanel) async {
        guard !Motion.reduceMotion else {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            panel.animator().alphaValue = 0
        }, completionHandler: nil)
        try? await Task.sleep(for: .milliseconds(160))
        panel.orderOut(nil)
    }
}
