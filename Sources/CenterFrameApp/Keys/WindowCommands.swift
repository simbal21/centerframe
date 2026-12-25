import AppKit
import CenterFrameCore

/// The fixed keyboard commands (SPEC §5, DECISIONS D10): F3, ⇧F3, ⌃⇧F3, ⌃⌥←/→/↑/↓, ⌃⌥⌫, ⌃⌥⌘0. The F3
/// combinations go through the key tap (`KeyTap`); the others are Carbon hotkeys. Without a
/// running tap none of the F3 combinations works (`HotKeyAction.worksWithoutKeyTap`: a Carbon
/// hotkey would take the key even when CenterFrame has nothing to do), which the menu reports.
@MainActor
final class WindowCommands {
    /// Hotkey ids are the action's position in `HotKeyAction.allCases` plus one.
    private static func hotKeyID(for action: HotKeyAction) -> UInt32 {
        UInt32((HotKeyAction.allCases.firstIndex(of: action) ?? 0) + 1)
    }
    /// How many "before" frames are remembered for F3's restore in clamshell mode.
    private static let maxSavedFrames = 16

    private struct SavedFrame {
        let window: WindowRef
        let frame: ScreenRect
    }

    private let model: AppModel
    private let worker: WindowWorker
    /// Actions whose shortcut cannot work right now (macOS refused it, or it needs the key tap).
    private(set) var failedRegistrations: [HotKeyAction] = []
    private var registeredIDs: Set<UInt32> = []
    /// Where windows were before F3 filled the frame. Memory only.
    private var savedFrames: [SavedFrame] = []
    /// Where F3 last put a window into the frame, by window number (MACOS.md fact 5); the 32
    /// used last.
    private var placedByF3 = BoundedMemory<CGWindowID, ScreenRect>(capacity: 32)

    var shelves: ShelfController?
    /// F3 on a music app's mini player switches back first (SPEC §10).
    var miniPlayers: MiniPlayers?
    /// ⌃⇧F3.
    var toggleFocusMode: (() -> Void)?
    /// ⌃⌥⌘0.
    var bringAllBack: (() -> Void)?
    /// Asked first when F3 is pressed: true if a window drag took it (the zone's size on drop).
    var dragF3Handler: (() -> Bool)?

    init(model: AppModel, worker: WindowWorker) {
        self.model = model
        self.worker = worker
    }

    /// One line per shortcut that can't work, for the menu ("To the Shelf (⇧F3) is not
    /// available"); the ones only the key tap serves are left to the menu's key-tap line.
    var hotKeyWarnings: [String] {
        HotKeyAction.warnings(failed: failedRegistrations, tapRunning: KeyTap.shared.isRunning)
            .map { "\($0.title) (\($0.shortcut.label)) is not available" }
    }

    /// Registers the fixed table. Call again after the key tap started or stopped: while the tap
    /// runs, no Carbon hotkey may hold an F3 combination, or it would catch the very presses the
    /// tap leaves to Mission Control (MACOS.md fact 36).
    func applyBindings() {
        for id in registeredIDs { HotKeyCenter.shared.unregister(id: id) }
        registeredIDs = []
        failedRegistrations = []
        let tapRunning = KeyTap.shared.isRunning
        var tapBindings: [Shortcut: HotKeyAction] = [:]
        for action in HotKeyAction.allCases {
            let shortcut = action.shortcut
            if action.usesKeyTap {
                tapBindings[shortcut] = action
                if tapRunning { continue }
                if !action.worksWithoutKeyTap {
                    failedRegistrations.append(action)
                    continue
                }
            }
            let id = Self.hotKeyID(for: action)
            if HotKeyCenter.shared.register(id: id, shortcut.hotKey, action: { [weak self] in self?.run(action) }) {
                registeredIDs.insert(id)
            } else {
                failedRegistrations.append(action)
            }
        }
        KeyTap.shared.bindings = tapBindings
    }

    /// Does what a shortcut stands for. Used by Carbon hotkeys and by the key tap.
    func run(_ action: HotKeyAction) {
        switch action {
        case .focusMode:
            guard model.canToggleFocusMode, !model.isPausedForSetup else { return }
            toggleFocusMode?()
        case .bringAllBack:
            // Safety: works even while the setup assistant is open.
            bringAllBack?()
        case .frameToggle, .toShelf, .leftHalf, .rightHalf, .topHalf, .bottomHalf, .almostMaximize:
            perform(action)
        }
    }

    private func perform(_ action: HotKeyAction) {
        guard model.isTrusted, !model.isPausedForSetup else { return }
        if action == .frameToggle, dragF3Handler?() == true { return }
        model.refreshDisplays()
        let displays = model.displays
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        Task {
            guard let hit = await worker.focusedWindow(frontPID: frontPID) else {
                NSSound.beep()
                return
            }
            await execute(action, on: hit, displays: displays)
        }
    }

    private func execute(_ action: HotKeyAction, on found: WindowHit, displays: [DisplayInfo]) async {
        var hit = found
        // A window waiting behind a tab (focused by ⌘Tab, say) counts as where it shows: that is
        // where it belongs, and which display it is on.
        if let id = hit.window.windowID, let card = shelves?.hiddenCard(of: id) {
            hit = WindowHit(window: hit.window, frame: card)
        }
        // F3 on a music app's mini player CenterFrame switched to: back to the big window, which
        // F3 then brings into the frame (SPEC §10).
        if action == .frameToggle, let miniPlayers {
            switch await miniPlayers.switchBack(pid: hit.window.pid, from: hit) {
            case .notApplicable: break
            case let .big(big): hit = big
            case .noBigWindow: return   // switched back, but there is nothing to move
            }
        }
        guard let display = Displays.display(for: hit.frame, in: displays) else {
            NSSound.beep()
            return
        }
        // F3 from a shelf brings the window back at its size from before; read it before the
        // release forgets it. ⇧F3 keeps it too, or the size from before a chain of placements
        // CenterFrame made, while the window still stands where they left it (SPEC §13).
        let shelvedSize = hit.window.windowID.flatMap { shelves?.shelvedSize(of: $0) }
        let sizeBefore = shelvedSize ?? hit.window.windowID.flatMap { SizeMemory.shared.peek($0, current: hit.frame) } ?? hit.frame.size
        let unshrunk = hit.window.windowID.flatMap { shelves?.sizeBeforeShrinking(of: $0) }
        // Any keyboard placement takes a window off its shelf first; a hidden one is back on
        // screen before the command moves it (its return must not overtake the command).
        shelves?.release(pid: hit.window.pid, windowID: hit.window.windowID, frame: hit.frame)
        await shelves?.finishReturns(for: hit.window.windowID)
        switch action {
        case .toShelf:
            await toShelf(hit, sizeBefore: sizeBefore, shown: unshrunk, on: display)
        case .frameToggle:
            await f3(hit, on: display, displays: displays, shelvedSize: shelvedSize)
        case .leftHalf, .rightHalf:
            await half(action == .leftHalf ? .left : .right, hit, on: display)
        case .topHalf, .bottomHalf:
            let (area, isFrame) = halvesArea(on: display)
            if isFrame { model.noteUsed(display) }
            let rect = FrameCommands.verticalHalf(action == .topHalf ? .top : .bottom, of: area, keeping: hit.frame, gap: LayoutEngine.gap)
            await worker.snap(hit.window, to: rect, within: FrameCommands.verticalHalfBounds(of: area, in: display.visibleFrame),
                              screen: display.visibleFrame)
        case .almostMaximize:
            // The size F3 gives on the MacBook, on whichever display the window is (SPEC §5).
            // `snap` records the size before for the F10 rule, like the halves.
            await worker.snap(hit.window, to: FrameCommands.almostMaximized(in: display.visibleFrame), within: display.visibleFrame)
        case .focusMode, .bringAllBack:
            break
        }
    }

    private func frameTarget(from display: DisplayInfo) -> DisplayInfo? {
        FrameCommands.f3Target(from: display, managed: model.displays.filter { model.hasFrame($0) },
                               lastUsedKey: model.lastManagedDisplayKey)
    }

    /// F3 (SPEC §5): into the frame; a window that fills it goes to the MacBook almost maximized,
    /// or back where it was in clamshell mode. A window coming off a shelf (`shelvedSize`) keeps
    /// its earlier size, centred in the frame, instead of filling it.
    private func f3(_ hit: WindowHit, on display: DisplayInfo, displays: [DisplayInfo], shelvedSize: ScreenSize?) async {
        guard let target = frameTarget(from: display),
              case let .success(layout)? = model.layout(for: target),
              let frame = layout.frame?.rect else {
            NSSound.beep()
            return
        }
        if let shelvedSize {
            let rect = FrameCommands.centered(shelvedSize, in: frame)
            remember(hit)
            model.noteUsed(target)
            if let id = hit.window.windowID { placedByF3[id] = nil }
            await worker.move(hit.window, to: rect, within: target.visibleFrame)
            return
        }
        let builtIn = displays.first(where: \.isBuiltIn)
        let placed = hit.window.windowID.flatMap { placedByF3[$0] }
        switch FrameCommands.f3(window: hit.frame, frame: frame, builtInVisible: builtIn?.visibleFrame, placedByF3: placed) {
        case let .toFrame(rect):
            remember(hit)
            model.noteUsed(target)
            Log.keys.debug("F3: into the frame \(String(describing: rect), privacy: .public)")
            await worker.snap(hit.window, to: rect, within: target.visibleFrame)
            // Remember where the window really ended up (apps with size limits or a fixed aspect
            // ratio never fill the frame exactly), so the next F3 still toggles.
            if let id = hit.window.windowID, let actual = await worker.reportedFrame(of: hit.window) {
                placedByF3[id] = actual
            }
        case let .toBuiltIn(rect):
            if let id = hit.window.windowID { placedByF3[id] = nil }
            guard let builtIn else { return }
            Log.keys.debug("F3: to the MacBook \(String(describing: rect), privacy: .public)")
            await worker.snap(hit.window, to: rect, within: builtIn.visibleFrame)
        case .restore:
            if let id = hit.window.windowID { placedByF3[id] = nil }
            guard let index = savedFrames.lastIndex(where: { $0.window.pid == hit.window.pid && CFEqual($0.window.element, hit.window.element) }) else {
                // Nothing remembered (placed by a drag, by macOS, or before a relaunch): 90 % of
                // its display, centred, so F3 still does something visible.
                let rect = FrameCommands.almostMaximized(in: display.visibleFrame)
                await worker.snap(hit.window, to: rect, within: display.visibleFrame)
                return
            }
            let before = savedFrames.remove(at: index).frame
            let home = Displays.display(for: before, in: displays) ?? display
            await worker.setFrame(hit.window, to: before.movedInside(home.visibleFrame), recordForF10: true)
        }
    }

    /// ⇧F3 (SPEC §5): onto a shelf of the managed monitor F3 would use; with the MacBook alone, a
    /// left tab there, or for a music app its mini player beside the lane (SPEC §10).
    private func toShelf(_ hit: WindowHit, sizeBefore: ScreenSize, shown: ScreenSize?, on display: DisplayInfo) async {
        let target = frameTarget(from: display)
            ?? (model.isManaged(display) ? display : model.displays.first { model.isManaged($0) })
        guard let shelves, let target, let id = hit.window.windowID else {
            NSSound.beep()
            return
        }
        model.noteUsed(target)
        if model.isTabsOnly(target), let miniPlayers, MiniPlayers.applies(to: hit.window.pid),
           await miniPlayers.showBesideLane(hit.window, id: id, returnTo: hit.frame, on: target) {
            return
        }
        shelves.parkBack(hit.window, id: id, size: sizeBefore, frame: hit.frame, shown: shown, on: target)
    }

    /// ⌃⌥← / ⌃⌥→ (SPEC §5): the left or right half of the frame on a display with one, of the
    /// almost-maximized area elsewhere. No cycling through other sizes.
    private func half(_ half: Half, _ hit: WindowHit, on display: DisplayInfo) async {
        let (area, isFrame) = halvesArea(on: display)
        if isFrame { model.noteUsed(display) }
        // A window its app keeps wider than the half (Mail: 942 pt) stays inside the area, at its side.
        await worker.snap(hit.window, to: FrameCommands.half(half, of: area, gap: LayoutEngine.gap), within: area,
                          screen: display.visibleFrame)
    }

    /// What the halves split: the frame on a display with one, else the almost-maximized area.
    private func halvesArea(on display: DisplayInfo) -> (area: ScreenRect, isFrame: Bool) {
        if model.hasFrame(display), case let .success(layout)? = model.layout(for: display), let frame = layout.frame?.rect {
            return (frame, true)
        }
        return (FrameCommands.almostMaximized(in: display.visibleFrame), false)
    }

    /// Keeps where a window was before F3 moved it (for clamshell mode, where there is no MacBook
    /// display to send it to).
    private func remember(_ hit: WindowHit) {
        savedFrames.removeAll { $0.window.pid == hit.window.pid && CFEqual($0.window.element, hit.window.element) }
        savedFrames.append(SavedFrame(window: hit.window, frame: hit.frame))
        if savedFrames.count > Self.maxSavedFrames { savedFrames.removeFirst() }
    }
}
