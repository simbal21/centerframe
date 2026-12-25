# CenterFrame: macOS facts the code relies on

How macOS really behaves where CenterFrame depends on it: measurements, quirks and the orderings and delays they
force. Read the relevant section before changing drag, keys, hiding, tabs or desktops; read §6 before any change to
hiding (DECISIONS D7). Behaviour is in `docs/SPEC.md`, the rules behind it in `docs/DECISIONS.md`.

**Citing.** Code and SPEC cite "MACOS.md fact N" or "MACOS.md §N". Fact and section numbers never change. A fact that
only concerned a removed feature keeps its number as a stub; its content is in "For later (v2)" at the end.

**Labels**
- **[M date]** measured or reproduced on the maintainer's Mac (numbers, logs, test runs), with the date.
- **[O date]** observed on the device (by the maintainer or in a log), not measured in numbers.
- **[A]** assumption: platform knowledge, design reasoning or a code comment, not verified on the device here.

**Where:** names the files that
depend on the fact today. `App:` = `Sources/CenterFrameApp/`, `Core:` = `Sources/CenterFrameCore/`. No line numbers.

**Test rig** [M 2026-10-24]: MacBook Pro 16", built-in display 1728 × 1117 pt; external monitor 3008 × 1692 pt
above-left of it (origin −633, −1692 in top-left coordinates), menu bar on it 30 pt (visible frame starts at −1662).
macOS 27.0.1 (26A434), arm64.

---

## 1. Accessibility (AX)

1. **AXPosition is stale during a title-bar drag on macOS 27**: it reports the pre-drag position until mouse-up,
   while the window server's bounds (`CGWindowListCopyWindowInfo`) move live. Follow a dragged window by its
   CGWindowID; AX only as fallback. Before this every one of ~60 drags ended "move: false". Consequence for the F10
   restore: compare with the frame from mouse-down, because by the first drag event the window server has already
   moved the window a few points (many on a flick).
   [M 2026-10-24] · Where: App: System/WindowWorker.swift (`frame(of:)`), Drag/DragController.swift
2. **The opposite right after our own AX set**: the window server can still report the OLD frame for a moment, while
   the AX read is already current. Rule: during a user drag trust the window server; after CenterFrame moved or
   resized a window trust AX (`reportedFrame`). Found by the old E2E matrix: the shelf never shrank windows (every
   app), and F3 needed one press too many for System Settings and Calculator.
   A shelf window's "placed" frame is therefore read back through AX after CenterFrame's own move
   (`notePlaced`), never taken from the window server right after it: a stale frame there made a settled window
   look "moved by something else" (device 2026-11-04). The same for a window out of its tab (`place`): a stale
   frame there would turn the next mouse-up into a "hand resize" and its tab-window size.
   [M 2026-10-26] · Where: App: System/WindowWorker.swift (`reportedFrame`),
   Keys/WindowCommands.swift, Shelf/ShelfLayout.swift (`settle`, `noteLayout`), Shelf/ShelfMotion.swift, Shelf/ShelfController.swift (`notePlaced`)
3. **Set a frame as size → position → size.** Moving to another display can clamp the first resize.
   [A, common window-manager pattern; supported by fact 4] · Where: App: System/AX.swift (`setFrame`)
4. **Apps hold a window to the old display's size while they take in a move.** Coming back from the 1728 pt MacBook,
   TextEdit took 1725 pt instead of 1735 pt and was then centred 5 pt in. Rule: if the result is smaller than asked,
   wait **80 ms** and set size + position once more.
   [M 2026-10-26] · Where: App: System/WindowWorker.swift (`snap`)
5. **Apps refuse exact sizes** (minimum sizes, size increments, fixed aspect ratio). Always read back the actual frame,
   then centre it in the zone / move it back inside the bounds. A window that can never fill the frame within 2 pt
   breaks a fill-based toggle, so F3 remembers the frame the window actually took (±4 pt) and toggles from that.
   Apps keep their top-left corner when they refuse a size: on a right shelf a window kept wider than asked runs past
   the screen's right edge, so it is put back at x = strip.maxX − its real width (SPEC §6 "Always inside the strip").
   [O 2026-10-26, QuickTime; O 2026-11-04, Spotify on the right shelf] · Where: App:
   System/WindowWorker.swift (`snap`, `move`), Keys/WindowCommands.swift (`placedByF3`), Shelf/ShelfLayout.swift
   (`settle`); Core: FrameCommands.swift (`placedTolerance` = 4), ShelfStrip.swift (`contained`, `sticksOut`)
6. **`AXEnhancedUserInterface`** (switched on by VoiceOver and some tools) makes some apps animate every AX-driven
   change. Switch it off on the app element for the duration of the set, then restore it.
   [A] · Where: App: System/AX.swift (`withoutEnhancedUI`)
7. **Every AX call needs a messaging timeout and must stay off the main thread.** 0.25 s per element
   (`AXUIElementSetMessagingTimeout`), 0.2 s in the live probe (`AX.probeTimeout`); an app that does not answer the
   first read will not answer the rest, so bail early. All calls run one at a time on the `WindowWorker` actor (two
   exceptions: the access probe, reads only, detached beside the worker; the capped last pass while quitting, fact
   73), so a hung app never freezes menu, overlay or cursor handling. Tab titles are read on the worker during
   layouts and cached, never on the main thread per mouse move. [A, design; SPEC non-functional "Performance"] ·
   Where: App: System/AX.swift, System/WindowWorker.swift, Shelf/ShelfLayout.swift (`lookUp`)
8. **Never use the system-wide AX hit test on clicks.** `AXUIElementCopyElementAtPosition` on every mouse-down
   (0.25 s timeout) made Mission Control "ultra laggy": there the element under the cursor belongs to the Dock, which
   was queried while it animated. Rule: a click costs nothing; only after **4 pt** of movement with the button down
   does one CGWindowList query find the window; the AX element is created from its pid, and only at drop time when
   something must change. The system-wide element is used only to ask for the focused app/window.
   [O 2026-10-24, maintainer] · Where: App: Drag/DragController.swift, System/WindowWorker.swift;
   Core: DragTracker.swift (`startDistance` = 4)
9. **`AXFocusedWindow` can be missing** (slow app, a window the app does not report as focused): F3 and ⌃⌥ keys were
   caught but moved nothing. Fallback: the frontmost app's front layer-0 window from the window server, matched to
   its AX window. The log had 196 "focus: no focused" lines.
   [M 2026-10-26] · Where: App: System/WindowWorker.swift (`focusedWindow`)
10. **The window number of an AX element is only available through the private `_AXUIElementGetWindow`**
    (`@_silgen_name`). Match by number first: correct even when two windows share a frame or AXPosition is stale;
    frame match (sum of edge distances ≤ 8 pt) only as fallback. It is one of the app's private calls, all documented in
    DECISIONS D6. [A, "stable for years, used by most window managers"] · Where: App: System/AX.swift (`windowID`),
    System/WindowWorker.swift (`window(pid:matching:windowID:)`)
11. **What counts as movable:** `AXSubrole` = `AXStandardWindow` or `AXDialog` (not palettes, sheets, popovers), not
    `AXFullScreen`, not `AXMinimized`, and `AXPosition` settable. Full-screen, minimized and immovable windows are
    skipped silently. [A, design] · Where: App: System/AX.swift (`isMovable`)
12. **Right after a drop the app may not list the window in `AXWindows` yet.** Retry: 5 attempts 50/60 ms apart
    normally, **16 attempts (~1 s)** for a drop onto a shelf or into the drop box; also keep the AX element noted at
    park time as fallback, so a slow lookup never leaves behind a window that should become a tab ("single AX lookups
    lost windows"). [O 2026-10-28] · Where: App: Drag/DragDrop.swift (`findWindow`),
    Shelf/ShelfLayout.swift (`lookUp`), Shelf/ShelfWindowObserver.swift (`ref(of:)`)
13. **Right after launch/login AX answers badly for a while.** Launch access check: 5 probes 1 s apart before calling
    the grant broken; reading the shelf record is retried every 2 s for a minute (30×).
    [O 2026-10-26] · Where: App: App/AppDelegate.swift (`confirmAccessAtLaunch`,
    `activate`)
14. **`AXRaise` only orders a window within its own app**; the frontmost app's windows stay above it. A window out of
    its tab must also activate its app (once per reveal). The app that was in front gets the keyboard back when the
    window goes back, unless the user clicked in the window or its tab.
    [O 2026-10-28, maintainer, build 295] · Where: App: Shelf/ShelfLayout.swift (`raise`),
    Shelf/ShelfMotion.swift, Tabs/TabReveal.swift (`activate`); Core: TabGroups.swift (`FocusReturn`)
15. **An accessory app is never active, so macOS may ignore a plain `activate()`.** Reliable sequence: `AXFrontmost`
    = true on the app element, `AXMain` + `AXFocused` = true and `AXRaise` on the window, then
    `NSRunningApplication.activate(from: .current)` (macOS 14 cooperative activation).
    [O 2026-10-26] · Where: App: System/WindowWorker.swift (`focus`), Tabs/TabReveal.swift
16. **Some apps rebuild a window's AX element while the window lives on** (destroy notification, window still
    there). A hidden window whose element was destroyed must be found again and brought back on screen, never
    forgotten off screen (root cause #5 of the lost windows). [O 2026-10-28] ·
    Where: App: Shelf/ShelfWindowObserver.swift, Safety/StrayRescue.swift (`windowDestroyed`)
17. **Closed windows:** `AXObserver` on `kAXUIElementDestroyedNotification`, one observer per app (it also carries
    `kAXFocusedWindowChangedNotification` for the stack shuffle, and per shelf window
    `kAXWindowMiniaturizedNotification`, `kAXMovedNotification` and `kAXResizedNotification`: those fire for
    CenterFrame's own moves too, so a move is judged only 0.5 s later, once CenterFrame's moves, the user's drag and
    the strip's layout are done); its run-loop source is removed when the app quits or its last watched window
    leaves; a quitting app is caught via `NSWorkspace.didTerminateApplicationNotification` (no AX calls on its
    elements then). The app settling the size in place (top kept, and the left edge or, on a right shelf, the right
    edge) is never "moved" within 3 s of CenterFrame's placement, however large: Spotify and Safari (animating)
    were released 0.5 s after their placement, before the minimum learning (fact 102) had its second read; on the
    right shelf Spotify then stuck out past the screen edge (device 2026-11-04, "moved by something else" in the
    log). Such a window sticking out of its strip is laid out again instead. Later only a size within the strip
    counts as settling, so macOS tiling a window from its place is still noticed.
    [A, design; O 2026-11-04] · Where: App: Shelf/ShelfWindowObserver.swift,
    Shelf/ShelfController.swift, Shelf/ShelfMovedElsewhere.swift; Core: ShelfStrip.swift (`movedByOthers`,
    `settledInPlace`, `settleTime`)
18. **Menu items via AX:** the first child of `AXMenuBar` is the Apple menu (skip it); walk top menus plus one submenu
    level; press with `AXPress` after checking `AXEnabled`. Each call has the 0.25 s timeout (fact 7).
    [A, design] · Where: App: System/WindowWorker.swift (`miniPlayerItem`, `pressMiniPlayerItem`)
19. **The setup probe's definition of "works":** ask up to 5 apps that have an on-screen window for `AXWindows`
    (0.2 s timeout, `AX.probeTimeout`); "readable" as soon as one `AXWindow` has a frame. See §8 for the
    broken-grant case.
    [M 2026-10-27] · Where: App: System/AX.swift (`probe`), UI/SetupController.swift

## 2. Window server (CGWindowList)

20. **Reading window bounds needs no Screen Recording** (only titles and contents would). The whole drag follow and
    most decisions use bounds only. [M 2026-10-24, drags verified] · Where: App: System/WindowServer.swift
21. **Filtering rules that work:** normal windows = `kCGWindowLayer` 0; skip alpha-0 windows and other tools'
    floating overlays (they do not take clicks); ignore windows ≤ 50 pt; `optionOnScreenOnly + excludeDesktopElements`
    for on-screen, `optionAll` to also see windows off every display, on other Spaces or minimized.
    [A, design] · Where: App: System/WindowServer.swift
22. **The Dock keeps a transparent screen-sized window (layer > 0) over its display.** Clicks fall through it except
    on the Dock bar; treat only the Dock's smaller windows as blocking. On the MacBook this transparent window used to
    block every drag. On macOS 27.2 it is the Dock's ONLY window (layer 20, 1728 × 1117 on the MacBook; read
    2026-11-05): the bar has no window of its own, so the window server cannot tell a click on the bar from one
    beside it. A Dock click is told by its display's usable area (cut off at the Dock's edge) and then the Dock's own
    Accessibility hit test (fact 146). [O 2026-10-25; R 2026-11-05] · Where: App: System/WindowServer.swift
    (`window(at:)`); Core: AppOpen.swift (`mayBeOnDock`)
23. **Detecting Mission Control:** it adds extra screen-sized Dock windows. Count them and compare with the fewest
    ever seen (the baseline). It is per Space: it starts over when screens change, on every Space change (counted
    afresh 0.5 s after it: a full-screen Space shows no such Dock window, a desktop one per display on macOS 27.2, so a
    baseline kept from a full-screen Space made every desktop look like Mission Control, device log 2026-11-06), and
    once things are calm again after sleep or lock. While the system sleeps or locks the baseline is held, because the
    count reads 0 there; a 0 kept as baseline ignored every drag after wake until a desktop switch (device log
    2026-11-10). More = Mission Control is open, so F3 / key 160 belongs to it
    (to close it). Mission Control is drawn by the Dock while the previous app stays frontmost, so the frontmost app
    tells nothing. Drags while Mission Control shows are not ours. One detector, shared by the key tap (on its own
    thread, fact 161) and the drag, with its baseline and one screen list (published by the main actor, new screens
    first, then the baseline starts over) behind a lock.
    [O 2026-10-25; ~28,700 count lines in the drag log] · Where: App: System/MissionControl.swift,
    System/WindowServer.swift (`dockScreenWindowCount`), Keys/KeyTap.swift (`handle`),
    Drag/DragController.swift (`beginDrag`), App/AppDelegate.swift (`screensChanged`)
24. **System UI is never moved:** owners `Dock`, `Window Server`, `WindowManager` (Stage Manager), `SystemUIServer`,
    `Control Center`, `Notification Center`, `Spotlight`, `loginwindow`, `screencaptureui`.
    [A] · Where: App: System/WindowServer.swift (`systemOwners`)
25. **macOS starts a resize a few points outside a window's border**: hit-test layer-0 windows with +6 pt; a drag
    counts as a resize only when it starts within 10 pt of the border.
    [A, design] · Where: App: System/WindowServer.swift (`resizeMargin`), Drag/DragController.swift;
    Core: Snapping.swift (`resizeBand` = 10, `isOnResizeBorder`)
26. **Finder is frontmost on the bare desktop** while its windows may sit below other apps' windows. "The front app
    has a window" must mean: the topmost layer-0 window belongs to the front app; otherwise F3 stays Mission Control.
    A full-screen top window (as large as its screen, ±2 pt) counts as none too: it can't be moved, and taking F3
    there only beeped. [O 2026-10-25] · Where: App: Keys/WindowCommands.swift (`frontAppOwnsTopWindow`);
    Core: HotKeys.swift (`KeyTarget`)
27. **`kCGWindowIsOnscreen` is false for minimized, hidden, other-Space and fully off-display windows.** Good as the
    "is it on this Space now" self-check (desktop hop); wrong as a membership test: hidden windows are "off screen"
    by design, and pruning them by position or on-screen state dropped every hidden window at the next layout.
    [O 2026-10-27] · Where: App: System/WindowServer.swift (`isOnScreen`),
    Shelf/ShelfLayout.swift (`pruneLeavers`), Tabs/TabReveal.swift (`hopToCurrentDesktop`)
28. **After mouse-up wait ~60 ms** before placing: the window server finishes its own drag and can otherwise undo the
    placement. [O 2026-10-24] · Where: App: Drag/DragDrop.swift (`mouseUp`)
29. **After an Accessibility move the window server shows the window at its new place up to ~0.4 s later**, and the
    app needs about two more refreshes to draw at the new size (see fact 81, handover).
    [O 2026-10-28] · Where: App: Motion/WindowAnimator.swift
30. **Window numbers start over after a reboot**; any record keyed by CGWindowID is meaningless after a restart.
    [O 2026-10-28, the maintainer's Mac] · Where: App: Safety/BootCheck.swift,
    Safety/ShelfRecordStore.swift
31. **Reveal hold from ONE CGWindowList call:** a pop-up menu of the app = a window at
    `CGWindowLevelForKey(.popUpMenuWindow)`; popovers/dropdowns = same-pid windows with layer ≠ 0; sheets = layer-0
    windows of the same app overlapping the revealed window. Shelf members, alpha-0 and screen-sized windows do not
    count. [O 2026-10-28] · Where: App: System/WindowServer.swift (`revealHolds`),
    Shelf/ShelfMouse.swift (`keepsRevealed`); Core: RevealHold.swift
32. **The window server may report the new Space a moment late** after `activeSpaceDidChangeNotification`: check
    again after 300 ms. That check of the tabs' cover runs at once (`TabTucker.checkNow`), not after the mouse rests:
    waiting for the mouse let tabs come back 1.5–3 s late after a desktop switch (device log 2026-11-05, build 382:
    a check already waiting, e.g. after the activation on the new desktop, swallowed the "now" and every mouse move
    pushed it on, until the 2 s timer looked). [A/O; D 2026-11-05] · Where: App: Tabs/TabLaneController.swift,
    Tabs/TabTucker.swift
33. **Idle cost:** nothing polls at a fast rate. The tab cover check is event-driven (app activate/hide/unhide, Space
    change) plus a timer while a tab is on screen: 2 s while the user is active, 8 s after a minute without
    input, 30 s after five (`SafetyPace`); the hidden-window backstop (5 s, away 30 s) runs only while a window is hidden; the tap watchdog is
    300 s (fact 39); the Accessibility check on the tap thread is 1 s while System Settings is open, else 5 s, away 30 s
    (`TrustWatch`, fact 160). No global mouse-move monitor runs unless a tab lane needs it (fact 184), and key events are
    watched only during a drag (since 2026-12-23). Timers get
    tolerance so macOS can coalesce wakeups. Idle sample: all threads blocked in `mach_msg`/workq.
    [M 2026-10-24 sample; design 2026-10-27] · Where: App: Tabs/TabTucker.swift,
    Safety/HiddenWindowGuard.swift, App/AppDelegate.swift

## 3. Drag, mouse and key taps

34. **On Apple keyboards F3 is the Mission Control key, key code 160** (99 only with "Use F1, F2 … as standard
    function keys"), and macOS handles it **before** any Carbon hotkey. Only a keyboard `CGEventTap`
    (`cgSessionEventTap`, `headInsertEventTap`, `defaultTap`, run-loop source on the tap thread, fact 161) sees it first and
    can swallow it. Carbon hotkeys remain the fallback when the tap is refused.
    [O 2026-10-25, the maintainer's test] · Where: App: Keys/KeyTap.swift; Core: HotKeys.swift (`missionControlKeyCode`)
35. **A swallowed key-down must take its key-up with it** (tracked by key code, whatever the modifiers are at
    key-up); repeats follow the first press. Swallowing only key-down sent macOS half a key press: Mission Control
    lagged, showed black frames and jumping thumbnails; taking every F3 made the Mission Control key dead.
    [O 2026-10-25] · Where: App: Keys/KeyTap.swift (`swallowed`)
36. **Release the Carbon hotkeys for F3 combinations and key 160 while the tap runs**, otherwise they catch the very
    presses the tap leaves to Mission Control. [O 2026-10-25] · Where: App: Keys/WindowCommands.swift
    (`applyBindings`)
37. **macOS 15+ refuses `RegisterEventHotKey` for combos whose only modifiers are ⌥ and/or ⇧** (plain function keys
    are fine). So ⇧F3 works only through the key tap; if the tap is not running the menu warns.
    [A, code comment] · Where: App: Keys/HotKeyCenter.swift, Keys/WindowCommands.swift,
    Keys/KeyTap.swift; Core: HotKeys.swift (`usesKeyTap`, `worksWithoutKeyTap`)
38. **The tap callback must be fast and must not call AX.** Decide with window-server queries only, return, then do
    the work async (`DispatchQueue.main.async`). macOS switches a slow tap off (`tapDisabledByTimeout`): seen 6 times
    in 2 minutes for the detent (mouse) tap. On that event re-enable at once and clear swallowed keys / the detent
    shift. Since 2026-11-05 both taps run on their own thread (fact 161), so a busy main thread no longer counts.
    [M 2026-10-27, drag log] · Where: App: System/EventTap.swift (`handle`), Keys/KeyTap.swift,
    Drag/DetentTap.swift; Core: TapState.swift (`KeyTapDecision.decide`)
39. **macOS can also switch a tap off without calling the callback.** Watchdog `CGEvent.tapIsEnabled`: every 2 s for
    the first 60 s after launch, then a 300 s backstop with 60 s tolerance (a 5 s timer meant 12 wakeups/min; now 0.2).
    [A/O] · Where: App: App/AppDelegate.swift (`keepKeysAlive`), System/EventTap.swift
    (`ensureEnabled`)
40. **At login the Accessibility grant or the event-tap service can arrive later than the app**, and a menu-bar app
    is rarely activated to notice: after a reboot F3 and ⌃⌥ did nothing until relaunch. Rule: re-check every 2 s for
    60 s, again on `sessionDidBecomeActive` and `didWake`, and on `didBecomeActive` start refused taps / stop taps when
    trust was revoked (a tap from before a revoked grant is dead).
    [O 2026-10-26 reboot] · Where: App: App/AppDelegate.swift (`keepKeysAlive`,
    `ensureKeysRunning`, `becameActive`)
41. **The window server moves a dragged window by the event's movement deltas, not its location**, and some apps
    resize from the deltas too. The sticky-edge detent therefore rewrites location AND `mouseEventDeltaX/Y` (both the
    double and the integer field), takes a `shift` from the pointer and gives it back on release. Rewriting only the
    position never held the window at a line (it passed it and jumped back on release). Clear the shift on every
    mouse-down, mouse-up, tap-disable and stop, so it cannot leak into an unrelated drag.
    [O 2026-10-26, maintainer] · Where: App: Drag/DetentTap.swift, Drag/DragController.swift
    (`publishDetent`); Core: TapState.swift (`DragSnapshot.detent`), Snapping.swift (`detent`, `detentDistance` = 10)
42. **Never correct a user resize live via AX:** the app recomputes its size from the mouse on every move and would
    fight it. Resize sticking is applied once on release (magnet **60 pt**, raised from 30 because the maintainer's resizes
    ended 150 / 166 / 48 pt from the line); live sticking only through event rewriting (fact 41).
    [M 2026-10-25 logs] · Where: App: Drag/DragDrop.swift (resize branch);
    Core: Snapping.swift (`resizeMagnet` = 60)
43. **⌥ during a resize is macOS's own "resize both sides"**, so it cannot be CenterFrame's free key: ⌘ = free (no
    lines, no sticking, no snap, no restore); ⌥ while moving hands the drag to macOS; ⌥ while resizing keeps the
    detent. [A, platform behaviour] · Where: Core: TapState.swift (`DragSnapshot.detent`),
    Drag/DragTargets.swift (`updateTargetCore`, `syncDropBox`)
44. **Global `NSEvent` monitors only observe**; changing or swallowing needs a `CGEventTap`. Mouse moves go through
    ONE global monitor (shelf hover, reveal hold and tab auto-hide share it), there only while one of them needs it (every
    move wakes the process, fact 184), throttled to 25 ms with a trailing check
    so the last move counts. The drag uses its own monitor for buttons (keys only while it runs) and works at most once per 7 ms.
    [A] · Where: App: Shelf/ShelfMouse.swift, Drag/DragController.swift (`start`)
45. **Quick grabs:** the first drag event already arrives 24–31 pt from the click, before the window server has moved
    the window. "Cursor moved but window didn't" must be measured from where tracking began and only after **150 ms**
    (it gave up after 7–14 ms and lost the lines). 20 pt is the move-detection distance.
    [M 2026-10-26] · Where: App: Drag/DragController.swift; Core: DragTracker.swift (`shouldGiveUp`)
46. **After a fast flick the dragged window has already left the mouse-down point** and the window below shows
    there; of the windows under the mouse-down point and under the cursor take the front-most.
    [O 2026-10-25] · Where: App: Drag/DragController.swift (`draggedWindow`)
47. **A title-bar drag of a zoomed/tiled window un-zooms it**, changing width AND height (both > 8 pt), which looked
    like a resize ("size changed") and was dropped. Only a drag that started at the border is a resize; width+height
    changing together from the title bar is an un-zoom, and it is a move like any other (SPEC §4).
    [O 2026-10-28] · Where: App: Drag/DragController.swift (`mouseDragged`); Core: DragTracker.swift (`isUnzoom`)
48. **macOS edge tiling (15+) acts at the very screen edge** (≤ 3 pt; edges shared with another display don't
    count). It cancelled drops into the MacBook's drop box at the edge and tiles the window at release: the box wins
    there, but parking waits **450 ms** so macOS's tiling settles first; elsewhere CenterFrame steps aside at the edge.
    [O 2026-10-28] · Where: App: Drag/DragDrop.swift (`tilingMayRun`), Drag/DragTargets.swift;
    Core: Snapping.swift (`EdgeTiling.screenEdgeMargin` = 3), TabsOnly.swift (`edgeTilingWait` = 0.45)
49. **Reading macOS's tiling settings:** undocumented keys in `com.apple.WindowManager`: `EnableTilingByEdgeDrag`,
    `EnableTopTilingByEdgeDrag` (default true, macOS 15+); `GloballyEnabled` is Stage Manager (default false, not read
    today). Read optionally, at most every 10 s (at a drag start), never written.
    [A] · Where: App: System/NativeTiling.swift, App/AppModel.swift (`refreshEdgeTiling`), Drag/DragController.swift
50. **Shortcut facts:** ⌘F3 is macOS "Show Desktop"; ⌃F3 has a macOS meaning; ⌃⇧F3 has none (so it is free for
    focus mode). ⌃↑ / ⌃↓ open Mission Control / App Exposé, and nothing may poll windows during that animation.
    Arrow keys always carry the fn flag, so ⌃← (switch Space) looks like fn⌃← (macOS tile); ⌃⌥←/→ are Carbon
    hotkeys, which match ⌃⌥ regardless of fn. [A] · Where: App: Keys/WindowCommands.swift,
    Keys/KeyTap.swift; Core: HotKeys.swift
51. **Plain clicks only:** a click handler on shelved windows must ignore modifiers, double clicks, presses that
    became a drag, and any running drag. Today: a back card comes to the front only on a mouse-up that was no move and
    no resize, and the focus-change shuffle waits until the button is up and skips while anything is dragged (see Open
    for modifiers and double clicks). [O 2026-10-27] · Where: App: Drag/DragDrop.swift
    (`bringBackCardToFront` call), Shelf/ShelfStacks.swift (`focusMayHaveChanged`)

## 4. Spaces / desktops

52. **There is no public API for "which Space is this?".** Workaround: probe panels: a 1 × 1, alpha 0,
    click-through, non-activating `NSPanel` WITHOUT `.canJoinAllSpaces` stays on the Space where it was ordered in;
    its `isOnActiveSpace` tells whether that Space is active. A probe that cannot be placed (full-screen Space) is
    retried at most once per second; probes found together mean two desktops were merged. Choices live in memory only
    (probes cannot survive a restart). Not verified on the device that an alpha-0 panel reliably reports
    `isOnActiveSpace` (see Open). [A] · Where: App: Tabs/TabDesktops.swift; Core: TabSpaces.swift
53. **An Accessibility move onto another display puts the window on that display's active Space.** That is the only
    public way to bring a window to the current desktop: hop out of sight to another display's corner and back to
    this display's corner, wait 120 ms, self-check `kCGWindowIsOnscreen`, log "desktop hop: ok/failed". On failure a
    click activates the app so macOS switches to the window's Space (depends on the setting "When switching to an
    application, switch to a Space with open windows"); hover then does nothing. A tab used on another display needs
    no hop: the move onto that display lands on its active Space.
    [A/O: built 2026-10-28 with a self-check; no recorded device result, see Open] ·
    Where: App: Tabs/TabReveal.swift (`hopToCurrentDesktop`, `tearOut`), Tabs/TabActions.swift (`bringHere`,
    `tabClicked`); Core: TabDisplays.swift (`DesktopHop`)
54. **With only the MacBook there is no second display to hop through** (since 2026-12-23 fact 183 is used instead;
    this one holds when the desktops cannot be read): tab panels must NOT join all Spaces; a tab
    lives on its window's own desktop. A panel stays on the desktop it was first ordered in on; ordering it in again
    from another desktop would move it away; make a new panel only while its window is on this desktop. The watchdog
    counts a window on another desktop as reachable through the tab standing there (or made there once the user
    comes to that desktop). Which desktop a hidden window is on is never read from "not on screen" (fact 131); in
    doubt the tab is made on the active desktop. A display that comes or goes for good switches modes and rebuilds
    all panels; one that blinks off does not (facts 62, 132). [A/O 2026-10-28; O 2026-11-04] · Where:
    App: Tabs/SideTabPanel.swift (`collectionBehavior`), Tabs/TabLaneController.swift (`refresh`), Tabs/TabPanelDesktops.swift (`orderIn`),
    Tabs/TabReachability.swift (`windowsWithVisibleTab`), Tabs/TabDesktops.swift (`membership`),
    System/SystemTransitions.swift (`tabMode`); Core: TabDisplays.swift
55. **Never call a hidden window out with a plain move while it lives on another Space** (it fails or drags the user
    along). It comes here only through the out-of-sight hop (fact 53, second display needed) or with its app (fact 183, MacBook alone); otherwise hover does
    nothing and a click activates the app.
    [A] · Where: App: Tabs/TabActions.swift (`tabHovered`, `bringHere`)
56. **Full-screen Spaces:** panels need `.fullScreenAuxiliary` to exist there. Without it no tab is on that Space and
    the watchdog saw every hidden window as tabless and would have released them all. The watchdog still skips a real
    full-screen Space where panels are ordered in but none is on it (never in MacBook-alone mode, never while a hidden
    window is on this Space). [O 2026-10-28] · Where: App: Tabs/SideTabPanel.swift,
    Tabs/TabLaneController.swift (`isOnSpaceWithoutTabs`); Core: HiddenWindowWatchdog.swift (`skipsCheck`)
57. **Collection behaviours that work:** tabs `[.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]`
    (MacBook alone: without `.canJoinAllSpaces`), `hidesOnDeactivate = false`, `animationBehavior = .none`; the zone
    overlay is one click-through panel per display on every Space; the drop box, Genie pictures and corner cover also
    join all Spaces. [A/O] · Where: App: Tabs/SideTabPanel.swift, Drag/Overlay.swift, Drag/DropBox.swift,
    Motion/WindowAnimator.swift, Safety/CornerCover.swift
58. **A window placed by AX lands on the active Space of its display** also for ordinary reveals: a window called out
    of a tab on another display (a mirror) comes out on that display's active desktop.
    [A] · Where: App: Shelf/ShelfLayout.swift (`place`)
180. **Another app's window cannot be brought into a full-screen Space with public API.** A full-screen Space holds
     only the full-screen app's own windows, its split-view partner and windows whose own app set
     `.fullScreenAuxiliary` (`NSWindow.h`: "can be shown with the fullscreen window"; only the owning process can set
     its `collectionBehavior`). Accessibility has no Space attribute (`AXAttributeConstants.h`); an AX move lands on
     the display's active *desktop*, not the full-screen Space (fact 53), so a tab there did nothing (maintainer,
     2026-11-05, macOS 27.2). Split View can only be entered by the user (Mission Control drag, green button, the app's
     "Full Screen Tile" menu) and would rearrange the user's full-screen Space; moving windows between Spaces needs
     private `CGS*` calls (yabai: with SIP partly off) — both against D5/D6. So the lanes of a display that shows a
     full-screen Space tuck away and the edge does not call them back; tucked counts as reachable for the watchdog
     (`tabIsReachable`). Detection, per display: the front-most on-screen layer-0 window that fills the display (full
     width, to the bottom, its top at the display's top or up to 44 pt below it for the notch strip), from the list
     the cover check reads anyway; its own app is asked `AXFullScreen` once per window on the worker (a zoomed or
     borderless window on a desktop says no); no answer → full screen only if exactly the display's size (fact 26).
     Nothing is re-read while Mission Control shows (fact 23). Log (`tabs`): "window N (app P) fills the display at …:
     full screen yes/no/no answer", "tabs tucked away on left: full screen", "tabs back on left: full screen left".
     [A research 2026-11-05 (SDK headers, yabai notes); O 2026-11-05 maintainer: tabs over a full-screen app did nothing;
     the tucking is device-unverified, see Open] · Where: App: Tabs/FullScreenSpaces.swift, Tabs/TabTucker.swift (`checkCover`, `isTucked`); Core: TabFullScreen.swift

183. **An app can be brought to another normal desktop with SIP on; not into a full-screen Space, and never a single
     window.** `CGSProcessAssignToSpace(cid, pid, space)` moves all windows of the app in about 2 ms; space 0 releases
     the assignment and the windows stay; no setting is written. Measured on 27.2 (2026-12-23) with Finder, Mail, Notes
     and Ghostty: normal desktop yes, full-screen Space no (the call still answers 0). Test with a `.regular` app: a
     window of an `.accessory` app (menu bar only) is let into full screen, and that made the first test, and build 444,
     wrong. Failed without an error for one window: `SLSMoveWindowsToManagedSpace`, the compat-ID workspace way (1006),
     `SLSSpaceAddWindowsAndRemoveFromSpaces`, `SLSAddWindowsToSpaces`, `SLSBridgedMoveWindowsToManagedSpaceOperation`.
     **Closed windows stay in `CGWindowListCopyWindowInfo` with a desktop** (Finder, Calendar, Safari, Spotify, Ghostty all
     had some): what really shows on a desktop, in sight or not, is `CGSCopyWindowsWithOptionsAndTags` with option 2
     (7 lists the closed and minimized ones too). [O 2026-12-23] ·
     Where: App: System/AppDesktop.swift, Tabs/TabReveal.swift (`bringAppHere`); Core: TabDisplays.swift (`AppPull`)

184. **A tracking area on a transparent, non-activating panel reports the mouse at the very screen edge (x = 0 and 1)
     without a global monitor.** So tucked tabs are called back by a 2 pt panel at the edge (`EdgeSensors`) and mouse moves
     elsewhere never wake CenterFrame. The position is checked again after the 150 ms rest, so a missed exit does no harm.
     [M 2026-12-23, synthetic mouse] · Where: App: Tabs/EdgeSensors.swift
185. **`NSGlassEffectView` sizes its `contentView` itself, starting from nothing**: springs set up at the content's first
     size break (the drop box's symbol sat at the bottom, the caption was gone). Lay the content out by hand in
     `layout()`. The glass draws its own edge and shadow. [M 2026-12-23, screenshot] · Where: App: Tabs/TabLook.swift
     (`TabSurface`), Drag/DropBox.swift
186. **The monitor flows can be tested without a monitor**: `CGVirtualDisplay` (private, test tool only, never in the app)
     adds a real second display; give it a profile in `config.json` first (key vendor-model-serial) and restore the file
     afterwards. Synthetic keys need real modifier presses (`flagsChanged` down and up): flags alone leave ⌃⌥ held for
     the whole session, and with ⌥ held macOS tiles every dragged window. Tabs on the MacBook become windows again while
     a display lies beside it. [M 2026-12-23]

## 5. Displays

59. **Display key:** vendor-model-serial; serials are often 0 → vendor-model-UUID-native pixel size. "Native" = the
    largest mode from `CGDisplayCopyAllDisplayModes` with `kCGDisplayShowDuplicateLowResolutionModes`, so changing the
    scaling does not change the key. Listing modes is slow → cache per display ID + hardware numbers. Identical
    monitors can share a key → key them by UUID, else left-to-right position.
    [A, design] · Where: App: System/DisplayService.swift; Core: Display.swift (`DisplayIdentity.key`,
    `DisplayKeys.disambiguate`)
60. **Coordinates:** AX and CoreGraphics use top-left origin on the primary (menu-bar) display, y down; AppKit uses
    bottom-left, y up. Primary = `NSScreen.screens.first`; conversion needs its height; one conversion (Core
    `Coordinates.flipped`, its own inverse), the mouse converted in one place. Prefer `CGEvent.location` (already
    top-left) over NSEvent. [A] · Where: Core: Coordinates.swift; App: System/GeometryBridge.swift
    (`MouseLocation`), Drag/DragController.swift (`start`)
61. **A display can still be listed after it was unplugged or fell asleep.** A window was placed on the shelf of a
    monitor the window server still listed. Before placing any window meant to be seen, check it against
    `NSScreen.screens` (≥ 50 × 50 pt visible), else move it to the nearest real screen and log it (screen guard).
    [O 2026-10-28] · Where: Core: ScreenGuard.swift; App: Safety/StrayRescue.swift (`onRealScreen`),
    Shelf/ShelfLayout.swift
62. **A briefly missing display (reconnecting, sleeping) must not end a shelf**, nor cost a hidden window its tab,
    nor switch the tab mode: a display counts as there until it was missing for 5 s of calm time
    (`DisplayPresence`); only then is it gone for good (its tabs are carried, SPEC §9). Hidden windows that came
    back on screen at once for a missing display were the cause of lost tabs on wake (fact 132). Only a zone gone
    from a valid layout of a display that is there ends a shelf at once. Trigger is
    `NSApplication.didChangeScreenParametersNotification`; re-reading displays is cheap enough before every drag and
    hotkey. [O 2026-10-25; O 2026-11-04] · Where: App: Shelf/ShelfLayout.swift (`giveUpIfGone`,
    `layoutWithoutZone`), System/SystemTransitions.swift, Shelf/ShelfCarry.swift, App/AppDelegate.swift
    (`screensChanged`, `calmAgain`); Core: SystemCalm.swift (`DisplayPresence`), TabCarry.swift
63. **Built-in reference size = display minus menu bar, deliberately NOT minus the Dock** (the Dock moves between
    displays and auto-hides; the frame must not jump). A changed full size means the scaling changed. Captured
    whenever the built-in display is connected so it is still known in clamshell mode; MacBook Pro presets are
    approximate. [A, design; MBP 16" = 1728 × 1117 pt measured 2026-10-24] · Where: Core: BuiltInReference.swift,
    Config.swift
64. **Hiding needs free space beyond the outer edge and below-right of the display.** Another display there would
    show the "hidden" window. With an external monitor to the MacBook's left or right the MacBook cannot hide windows:
    no drop box there, tabs move to the monitor. Corner check is generous (from maxY − 130, 3000 × 2000 pt; beyond
    the edge 2000 pt). [A/O 2026-10-27] · Where: Core: HidingSpot.swift (`canHide`, `cornerIsFree`);
    App: Shelf/ShelfLayout.swift, Drag/DragTargets.swift (`dropBoxApplies`)
65. **`visibleFrame` excludes menu bar and Dock**; the tab edge trigger is limited to the visible height (menu bar,
    Dock side). [O 2026-10-28] · Where: Core: TabAutoHide.swift (`edgeTrigger`)
66. **Retina:** captures at `backingScaleFactor`, capped at 1200 px wide; hand-made overlay layers need
    `contentsScale`. [A] · Where: App: Motion/WindowAnimator.swift (`snapshot`), Drag/Overlay.swift

## 6. Hiding / parking windows

67. **macOS refuses to move a window entirely off every display.** Pushed only sideways it keeps up to ~40 pt on
    screen (the old glide parking left a 40 pt sliver of the real window next to its picture).
    [M 2026-10-28] · Where: Core: HidingSpot.swift
68. **Bottom-right corner parking, measured:** macOS always keeps a **1 pt column** on screen and lifts the window
    **107 pt (Finder 127 pt)** above the bottom whatever position was asked (a 691 × 518 window from y 1116 to 1010,
    Finder to 990); pushed fully past the edge it brings back 40 pt. The drag log confirms (1727, 1010, 691 × 518).
    So the column left on screen is as tall as the lift (up to ~127 pt) for any window taller than that; the corner
    cover takes its height from the window server's frame. A parked window reaches as far below and right of its
    display as it is large: the corner must be free of other displays for the window's whole size (`cornerIsFree`:
    at least 3000 × 2000 pt or the display's own size from 130 pt above its bottom; no window is asked to wait
    larger than its display, `parkingSize`; one its app keeps larger, over 3000 × 2000 pt, could reach past that
    area: not seen so far). [M 2026-10-28, titled test window moved by AX; the lift for windows larger than
    1000 pt not measured] · Where: Core: HidingSpot.swift (`cornerFrame`, `cornerIsFree`); App:
    Safety/CornerCover.swift
69. **Do not shrink parked windows** (until 2026-11-06 they were asked for 1 × 1 and ended at the app's minimum,
    e.g. Ghostty 105 × 33, for a shorter leftover column). Shrunk, apps remember that frame and open NEW windows tiny
    (Ghostty did, 2026-11-06), and Mission Control shows the parked windows tiny and "laggy" (maintainer: "better if
    they are kept at the size they are"). A window waits at the size it comes out at (its card,
    `parkingSize`), so the way back is only a move and its app has it drawn at that size already. Move it to the
    corner BEFORE sizing it (`WindowWorker.park`: position, size, position; `setFrame` sizes first, which would show
    a resize on screen). Take the picture before the move. Do not re-ask at every layout: a parked window never
    matches the asked frame (lifted); it counts as parked in its corner at the asked size or larger (its app's
    minimum) but never larger than its display (`isParked`); one found at another size (shrunk by an older build,
    its card changed, larger than the display) is given its size once per size asked, out of sight (log "hide:
    window N waits in the corner at W×H; given its size …"); an app that keeps it otherwise (a fixed or maximum
    size, a terminal snapping to whole cells) is not asked again for that size (`parkAsked`). Only an exact
    parking spot (`isCornerSpot`, the corner frame's origin) is treated so, never a visible target that merely lies
    near a corner (a monitor right of the MacBook). Recognise parked windows by position only (left
    edge at display.maxX − 1 ± 3, top between maxY − 400 and maxY + 1; lift allowance 400 pt for other macOS
    versions / taller title bars). [M 2026-10-28; O 2026-11-06 for the tiny new windows] · Where: Core:
    HidingSpot.swift (`parkingSize`, `isParked`, `isCornerSpot`, `isInCorner`, `cornerLift`); App:
    Shelf/ShelfMotion.swift (already-parked check, picture before the jump, `jumpTo`), Shelf/ShelfState.swift
    (`parkAsked`), System/WindowWorker.swift (`park`)
70. **macOS lets a window go much further past the RIGHT edge than past the left one**; hiding at the left kept wide
    windows partly visible. Always use the bottom-right corner, whatever the shelf's side.
    [O 2026-10-27] · Where: Core: HidingSpot.swift (`cornerFrame`)
71. **Corner cover:** the 1 pt leftover is covered by a click-through panel ordered just above the parked window
    (`order(.above, relativeTo: windowNumber)`), showing that slice of the wallpaper. Never read the desktop picture
    file: it may lie in a TCC-protected folder (for example `~/Desktop`); reading it asked for Desktop-folder access and
    blocked the main thread until answered. Take the slice with ScreenCaptureKit (wallpaper layer only:
    `windowLayer ≤ desktopWindow level + 1`; icons are ~20 levels up), only with Screen Recording; without it no
    cover. `desktopImageURL` only as cache key. The cover panel gets `sharingType = .none` so it never appears in
    captures. [O 2026-10-28] · Where: App: Safety/CornerCover.swift, Safety/HiddenWindowGuard.swift
72. **Apps save window positions while a window is parked.** Mail saved its window in the hiding corner; after the
    restart macOS reopened it there with a new window number and CenterFrame could not bring it forward.
    Countermeasures: `NSWorkspace.willPowerOffNotification` → bring every hidden window back before apps save state
    (shelves resume after 90 s if the Mac does not go down); new boot via `sysctl kern.boottime` (> 2 s difference)
    → drop the record, rejoin nothing; rescue windows lying exactly in a hiding spot (centred on the main display,
    at least 720 × 520 if shrunk below 320 × 240) at launch, once things are calm after wake, unlock, session active
    or display changes (fact 132), 2 s and 6 s after any app launch (apps reopen windows late; skipped while things
    are under way). Other apps' own off-screen windows are
    left alone. [O 2026-10-28, the maintainer's Mac] · Where: App: Safety/QuitReturns.swift
    (`powerOffComing`), Safety/StrayRescue.swift (`rescueStrayWindows`), Safety/BootCheck.swift,
    App/AppDelegate.swift; Core: StrayWindows.swift, ShelfRecord.swift
73. **Quitting must always finish and bring windows back.** `NSApp.terminate` inside the main-queue SIGTERM handler
    deadlocked (`terminateLater` runs a nested loop waiting for main-queue work) and kept CenterFrame alive after
    pkill/logout: hop out via `RunLoop.main.perform`. Handle SIGTERM, SIGINT, SIGHUP the same (`signal(SIG_IGN)` +
    DispatchSource). Quitting has **3 s in all**, one deadline from `applicationShouldTerminate`: a worker stuck on an
    app that ignores AX is left after 2.25 s; `applicationWillTerminate` stops the key taps and ends their thread
    (fact 161) and brings every hidden window back synchronously in what is left,
    starting no AX call that could end past the deadline. [O 2026-10-27] ·
    Where: App: App/main.swift, App/AppDelegate.swift (`applicationShouldTerminate`, `applicationWillTerminate`),
    Safety/QuitReturns.swift (`bringAllBackNow`)
74. **Stagger windows returning from tabs** (each one title bar lower), or they all land on the same spot.
    [O 2026-10-27] · Where: App: Safety/HiddenWindows.swift
75. **Order of operations so nothing is lost:** tab panel on screen BEFORE its window goes out of sight; record file
    written before anything moves out of sight; never write the record before it was read at launch; a window coming
    back stays counted as hidden until it really is on screen; anything that takes a window off its shelf brings a
    hidden one back first. (Lost-windows root causes #2, #4, #6.) [O 2026-10-28] ·
    Where: App: Shelf/ShelfLayout.swift (`place`), Shelf/ShelfMotion.swift (`prepareTab` first),
    Shelf/ShelfController.swift, Safety/ShelfRecordStore.swift
76. **Watchdog timing:** a hidden window without a reachable tab is returned after a 1.5 s grace; checked on every
    relevant event plus one re-check after 2.5 s, and a 5 s backstop timer only while something is hidden or owed a
    way back. A tab counts by state (ordered in on this Space and overlapping a display, or tucked by auto-hide),
    not by geometry. It pauses (clocks start over) while sleep, lock, another session or a display change is under
    way and for a settle time after (fact 132), and leaves alone the hidden windows of a briefly missing display and
    windows just carried to another shelf (until that shelf's next layout, at most 10 s). [A, design 2026-10-28;
    O 2026-11-04] · Where: App: Safety/HiddenWindowGuard.swift,
    Safety/HiddenWindows.swift, Tabs/TabReachability.swift (`windowsWithVisibleTab`), Shelf/ShelfCarry.swift
    (`exemptFromWatchdog`); Core: HiddenWindowWatchdog.swift

## 7. Animation and ScreenCaptureKit

77. **macOS lets another app only move and resize windows** (AX); it cannot rotate, scale content, blur or fade
    them. Any Genie effect needs a still picture in CenterFrame's own overlay (DECISIONS D3, D4).
    [A] · Where: App: Motion/WindowAnimator.swift
78. **Stepped AX animation:** eased frames over 0.2 s, time-based (each step goes where the curve is at that moment,
    at most every 1/60 s), so a fast app gets about 12 steps and a slower one fewer (6 fixed steps looked stuttery
    on hover, design review 2026-11-04); if the first step takes > 60 ms the app is slow: stop stepping and just set
    the final frame. Never animate a window being dragged; every step re-checks
    that the move is still current. Out of sight or with Reduce Motion: one jump. Slow apps step visibly.
    [O 2026-10-28] · Where: App: Shelf/ShelfMotion.swift (`stepped`)
79. **ScreenCaptureKit can stall** (a re-approval prompt, right after wake): race every capture against **400 ms**; a
    late picture is dropped and the window simply jumps. [A/O 2026-10-27] · Where: App: Motion/WindowAnimator.swift
80. **Single-window still recipe:** `SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)`
    (also finds off-screen windows), `SCContentFilter(desktopIndependentWindow:)`, `ignoreShadowsSingleWindow = true`,
    `showsCursor = false`. Size: the window server's frame at the display's full backing scale, at most 3000 px on
    the longest side and 6 Mpx (the old 1200 px cap made a 1281 pt window on a 2× display half resolution, visibly
    softer than the real window at the handover); a still kept behind a tab is cut to its out size × scale (a few
    MB each). Corners: a capture whose four corner pixels are transparent is kept as it is (the window's own
    corners); one with square corners gets 20 pt cut in, a little rounder than a macOS 26 window, so no square
    corner shows outside the real window (which of the two macOS delivers is not yet seen on the device). The pixel
    work (corners, cutting a kept still, probe thumbnails) runs off the main thread: animations and layouts share it
    (the event taps have their own thread since 2026-11-05, fact 161). The window list is shared for a second
    (fact 162). All stills kept behind tabs together stay under 120 MB (`keptBudget`); over it the oldest is dropped and
    that window jumps out once.
    `CGPreflightScreenCaptureAccess()` checks without prompting. [A/O 2026-10-28; A 2026-11-05] ·
    Where: App: Motion/WindowAnimator.swift (`snapshot`, `roundedCorners`, `keepable`)
81. **Handover out of a tab:** the real window is placed, raised and activated UNDER the picture in the motion's
    last quarter, when the picture is within 4 pt of the window, less ~30 ms for the Accessibility move to show
    (`GenieWarp.handoverStart`); the wait until the window server shows it there (≤ 0.4 s, or unchanged for 80 ms
    within 40 pt if the app picked its own size, plus two refreshes) and the redraw wait (fact 139) run during
    the motion's tail; follow if it chose another size; then the picture fades (0.09 s). The window is sized in the
    hiding corner before the picture pours out (fact 137), so the handover is only a move. Into a tab: the picture
    starts at the window server's frame of the window (what is on screen; the still has that size) and the window
    leaves once the picture has been on screen for two refreshes of the real display (a display link, not a 60 Hz
    sleep; the display runs at 120 Hz); the motion starts as soon as the park call returns and never overlaps it
    (the spring is front-loaded: the strips nearest the tab move away in the first frame, and whatever the window
    server still showed of the real window would be exposed next to a shrinking picture). Removing the picture
    20 ms after placing showed the app not yet redrawn, and raising after the picture was gone showed a late jump.
    One picture at a time per display: a window coming out waits (≤ 1.5 s) until the one going back there is fully in; both
    pictures moving at once looked like a glitch (device 2026-11-04: "genie start … into tab" right after "… out of
    tab"). Funnel durations: 0.25 s; a window going back because another tab was pointed at 0.2 s (a switch felt slow
    at 2 × 0.35 s; maintainer 2026-11-04), still strictly one after the other. Reading the log: the "genie timing:"
    lines give each phase (out: arrive at / planned, arrive, settle, drawn, waited after motion, fade; into: tab
    ready, capture, picture on screen, park, motion). [O 2026-10-28; O 2026-11-04] ·
    Where: App: Motion/WindowAnimator.swift, Motion/Motion.swift (`Refresh`), Shelf/ShelfMotion.swift
    (`arrive`), Shelf/ShelfLayout.swift (`place`), Tabs/TabReveal.swift (`setRevealedWindow`, `waitForTabTraffic`);
    Core: TabTraffic.swift, GenieWarp.swift (`handoverStart`)
181. **Into a tab the picture stands directly above its window in the stack, not above all.** The panel is `.normal`
     and ordered `order(.above, relativeTo: <the real window's number>)` (another app's window); before the window is
     parked, the window list must show it directly above that window (only CenterFrame's own windows between,
     `WindowOrder.isJustAbove`), else it falls back to `pictureLevel` above all (log `genie order: … (ok)` /
     `(failed: …)`). Why: above all, a window that came in front of it (the keyboard handed back, a click) was covered
     again by the picture: "disappears behind it for a moment and jumps to the front again" (maintainer, 2026-11-12). Out of
     a tab the picture stays above all (the window comes to the front anyway). Seen on the device (build 440, 2026-11-12):
     every run `(ok)`. The keyboard goes back to the app in front before only once this picture covers the window
     (`handFocusBackSoon`, at most 0.8 s): taken after it, the picture showed the window inactive, and Mail, Finder and
     Calendar (active look differs) never matched it coming out (device log 2026-11-12: Mail 16 of 16 handovers
     "drawn", Ghostty 9 of 9 "like its picture"). Log `focus back: window … (picture on screen | after move | timeout)`.
     [A 2026-11-12] · Where: App: Motion/WindowAnimator.swift (`genie`, `orderProblem`);
     Core: WindowOrder.swift
182. **AppKit moves a borderless panel down below the menu bar, at any level.** A panel asked with its top 20 pt
     above the screen landed with its top at the menu bar's bottom (y 33), at `.normal` and `.floating` alike
     (test 2026-11-12). The picture panels add a 72 pt shadow margin, so every window less than 105 pt below the top
     edge (the top tab's) had its genie drawn that much lower: coming out the window "jumps up a bit, like
     snapping in" at the end, going in it went "slightly below" its tab (maintainer, 2026-11-12). Picture panels override
     `constrainFrameRect` to stand exactly where put (same test: top at −20 as asked). [A 2026-11-12] ·
     Where: App: Motion/PicturePanel.swift (WindowAnimator, PinnedCarry)
82. **Genie needs 64 strips** (28 showed a staircase), and strips must share their edges (a hair of overlap) or they
    drift apart into blinds with the desktop showing through. [O 2026-10-27] ·
    Where: App: Motion/WindowAnimator.swift (`stripCount`); Core: GenieWarp.swift. The overlap is 0.5 pt with the
    strip showing that much more of the picture (`contentsRect`), so its content is not stretched; at the window's
    own end the picture is one whole layer (no strips), pixel for pixel like the window (fact 138).
83. **A window's `CADisplayLink` is never called while the window is on no display.** Tabs sliding in from past the
    edge were stranded off screen while their windows hid (lost-windows root cause #1). Take the link from the target
    `NSScreen` (`screen.displayLink`, macOS 14+); with no screen finish at once; a cancel or timeout puts the panel at
    its target, never halfway. [O 2026-10-28] · Where: App: Motion/Motion.swift (`SpringDriver`,
    `FrameMotion`)
84. **Spring numbers:** response 0.35 s, damping 0.8 (tabs, drop box: slight overshoot) or 1.0 (pictures, which must
    stay inside their overlay). Reduce Motion (`accessibilityDisplayShouldReduceMotion`) = jumps/fades only.
    [A, design] · Where: App: Motion/Motion.swift (`Spring`)
85. **Panels: move to the goal frame before ordering in** (no flash at a stale frame). Draw a vibrancy panel once off
    screen before its first fade-in (backing store and blur ready; otherwise shape first, blur later). Do not use
    `alphaValue < 1` as "not shown": it restarted the fade on every mouse move. Use a generation counter so a late
    fade-out never hides a re-shown panel. [O 2026-10-28] · Where: App: Drag/DropBox.swift,
    Tabs/TabPanelDesktops.swift (`orderIn`)
86. **Levels:** pictures at `.floating`, tabs at `.floating + 1`, so a picture flows under its tab. A tab must be fully
    there (untucked, slid in, in front; wait ≤ 0.3 s) before the picture flows. [O 2026-10-28] ·
    Where: App: Motion/Motion.swift (`pictureLevel`, `tabLevel`), Tabs/TabLaneController.swift (`prepareTab`)
87. **`NSVisualEffectView` is not clipped by a layer's `cornerRadius`**: square corners leaked around the tabs. Clip a
    material view with its `maskImage` instead (a stretchable rounded image, `capInsets` = the radius), which follows
    every frame the panel goes through; content on top is drawn in a plain view. Transparent window, `hasShadow =
    false` (the system shadow follows the window rectangle and is recomputed at every frame step). A panel that never
    becomes key needs `state = .active`, or the material looks inactive (flat). [O 2026-10-28 for the leak; A for
    the mask, not yet seen on the device] · Where: App: Tabs/TabLook.swift, Tabs/SideTabView.swift,
    Drag/DropBox.swift
88. **Rotating an already rotated label frame at every layout makes it vanish**: lay it out flat around its centre,
    then rotate. The tab title is now drawn along the tab in `draw(_:)` with a rotated context (no text field), which
    also gives it the tab's full length. [O 2026-10-27] · Where: App: Tabs/TabFace.swift
89. **Overlay flip bug on macOS 27:** a flipped `NSView` plus `isGeometryFlipped` on its container layer both took
    effect, drawing every line mirrored around the monitor's middle. AppKit does not reliably flip hand-added layers:
    use no flip and convert rects by hand. Verified with a capture: frame top drawn at 217.5 pt, layout 217.9 pt.
    [M 2026-10-25] · Where: App: Drag/Overlay.swift
90. **Overlay cost:** fade only on appear (0.12 s) / disappear (0.16 s), never per drag event; redraw only when
    content changes; hide only if visible. [O 2026-10-24/25] · Where: App: Drag/Overlay.swift,
    Drag/DragTargets.swift (`show`, `clearTarget`)
137. **Coming out of a tab, apps keep their own minimum:** asked for the standard tab size, Calendar landed at
     900 × 518 (asked 691 × 518), Spotify at 800 × 600 (device log 2026-11-05, "handover: … asked … landed"). The
     picture flowed to the asked size and snapped to the real one in 0.12 s, and the record kept the asked size.
     The window waits in the hiding corner at its out size (fact 69); waiting at another size (its card changed,
     or its app keeps it larger) it is first asked for its out size there (an app applies its minimum at once), the
     size is read back through Accessibility, and the picture pours out to that size (`RevealFit.grown`: the edge beside the lane and the vertical middle stay). The app also lays out
     and draws the window at that size out of sight during the funnel, so the handover is only a move. The size
     the app kept is remembered with the window (`outMinimum`, memory only) and sizes every later reveal, mirror
     tab and tear-out; it never sends a column window behind a tab (that stays fact 102). A landing larger than
     asked teaches it too; a smaller one lowers it. Only a landing in sight and out of the corner counts (the wait for
     the window server can end with it still shown in the corner), and none smaller than 160 × 100 pt or half what
     was asked (a frame read mid-move). Sized in the corner only when the picture flows (Screen Recording, which also
     covers the corner, and no Reduce Motion). An app that moves the window into sight itself while it is sized in
     the corner gets no picture: it just comes out. [O 2026-11-05 for the sizes; A for the pre-sizing] ·
     Where: Core: RevealFit.swift, ShelfStrip.swift (`Card.outMinimum`); App: Shelf/ShelfMotion.swift (`move`),
     Shelf/ShelfController.swift (`outMinimum`), Tabs/ShelfTabs.swift, Tabs/TabReveal.swift (`tearOut`)
138. **The picture must look like the window at the swap:** the still has no shadow (`ignoreShadowsSingleWindow`),
     so the window's shadow popped off going in and on coming out. The picture now casts a window-like shadow from
     its own alpha (a container layer with shadow and no `shadowPath`, so rounded corners and the funnel cast the
     right shape; a soft one, larger for the active window, and a thin dark edge), full at the window's end and
     gone by 45 % of the way to the tab; out of the tab it fades (0.1 s) once the real window is under the picture
     and casts its own. Shadow numbers (active: radius 22, drop 14, 0.42; inactive: 12, 6, 0.26; edge 1.5, 0.28)
     are a first guess to judge on the device. Layers carry the display's backing scale. [A 2026-11-05] ·
     Where: App: Motion/WindowAnimator.swift (`genie`, `shadow`, `shadowPresence`)
139. **Apps redraw late after a resize** (Mail, Spotify going from the parked size to full size): two refreshes
     after landing showed the picture fading into a window still laying out its content. Out of a tab the picture
     now stays until the app has drawn: 96 px wide captures of the real window (same single-window filter, memory
     only, cut to a 48 × 36 grey thumbnail and dropped at once, D3) a refresh apart, until two agree after the app
     had time to draw (it changed meanwhile, or 120 ms since its resize; pre-sized in the corner, where an app may not
     draw, two more captures after the first one in sight must agree with it), or one looks like the picture; at
     most 450 ms in all, finding the window for the captures included (ScreenCaptureKit can stall, fact 79); stops
     at once when a newer move takes over. Without
     Screen Recording there is no picture and no probe. The log line "handover: … (drawn | like its picture |
     limit | …)" says how it ended. [A 2026-11-05] · Where: App: Motion/WindowAnimator.swift (`waitUntilDrawn`,
     `WindowProbe`)
145. **A window carried by its tab: the still follows, the real window waits.** Every Accessibility move is a
     message to the window's app (fact 78: a slow app takes > 60 ms a step), so a window moved along with a dragged
     tab lags and stutters; a picture in CenterFrame's own panel moves at the display's pace. So a pinned tab's drag
     shows the window's still over the window, then moves the real window once to its display's hiding corner AT
     ITS OWN SIZE (out of sight like a parked window, D8; no resize, so nothing must redraw), moves only the picture
     while the tab moves, and on release glides the picture to the landing frame, puts the window there in one move
     (a move only), waits until the window server shows it there (≤ 0.4 s) plus two refreshes and fades the picture
     (0.14 s). Layouts leave the window alone meanwhile (`StripState.carried`); a mouse-up never seen ends it after
     0.5 s without a button. Without Screen Recording (or until the still is there, ≤ 400 ms, fact 79) the real window
     moves itself, at most every 1/30 s, one move at a time, the last target always sent. Each carry has a token
     (`StripState.carried`): a new drag during the previous landing (0.6–1 s) starts from where that landing puts the
     window (never from the window server's frame, which may be the corner) and moves nothing until it is over; a
     late landing ends only its own carry; every move first checks the carry still runs (`carries`: not put back,
     ⇧F3, focus mode off, the window gone or the app hidden, `stopCarry`; not quitting). [A, check on the device:
     that the corner at full size shows no more than the parked column, and how the picture's drag feels] ·
     The same holds for every other pinned window the drag pushes along (2026-11-05): each gets its own carry,
     picture and token once it has to move. ·
     Where: App: Tabs/PinnedCarry.swift, Tabs/TabReorder.swift (`pinnedDragMoved`, `travel`), Tabs/SideTabView.swift
     (`travel`), Tabs/TabPins.swift (`pinnedDragPreview`, `carries`), Shelf/ShelfMotion.swift (`undisturbed`); Core:
     PinnedStack.swift, ShelfStripTabs.swift, TabDrag.swift (`rubberBand`)
146. **An activation notice does not say who asked for it.** `NSWorkspace.didActivateApplicationNotification`
     comes alike for a Dock click, ⌘-Tab, Spotlight, a link, `open`, CenterFrame's own activations (`activate(from:)`,
     `AXFrontmost` set by `WindowWorker.focus`) and macOS' own: a click on the wallpaper activates Finder; after ⌘Q,
     ⌘H, a last window or Settings closed macOS brings the next app to the front; switched to a desktop, it
     activates the app in front there (review 2026-11-05: each of those popped a tab out). So every activation of an
     app with tabs is judged from what was seen around it (`AppOpen.classify`, SPEC §7 "From anywhere"): every
     cause counts except the exclusions, which come from (a) CenterFrame's own activations, noted before and again
     after the real activation, 1.5 s; (b) the app in front quitting or hiding: macOS usually posts deactivate(A),
     activate(B), then hidden/terminated(A), a slow app seconds later (review 2026-11-06), so it counts from 0.5 s
     before the activation (any app) up to the decision (the app that was in front), and the app in front before
     counts as gone when `NSRunningApplication` is nil, `isTerminated` or `isHidden` at the decision (order-
     independent; also covers Quit from the menu bar or the Dock's menu), and a slow app that quits or hides only
     within 1.5 s after the tab came out sends the pinned window back (`TabOpenWatch`). All of (b) only for an
     ordinary app (`activationPolicy == .regular`): launchers and helpers (Raycast, Alfred, 1Password's quick access,
     maybe Spotlight on macOS 27) hide themselves whenever they open something and would block every open; (c) ⌘W/⌘M/⌘Q/⌘H seen by the key tap
     (`WindowKeyWatch`, key codes 13/46/12/4 with ⌘), a left click on an ordinary window (counted from its mouse-up,
     where a close button acts, when the latest mouse-down was on a window; one window-server call per click while another app than the one in front has tabs,
     `WindowServer.clickTarget`) or `NSWindow.willClose` of CenterFrame's own titled windows, within 0.5 s, the
     clicked/keyed app counting only when the app in front before (tracked from the activation notices) shows no
     ordinary window here now; (d) a click on no listed window (the wallpaper; desktop elements are not listed, the
     Dock's screen-sized window is skipped, a click near the Dock's edge counts only when the Dock names no item
     there) within 0.5 s; (e) `activeSpaceDidChange` within 1 s before the activation, or between the activation and
     the decision; the one exception: only the MacBook (tabs on their own desktop), a change after the activation
     while none of the app's tabbed windows was on this desktop at the activation is macOS going to its windows and
     counts. With a monitor (tabs on every desktop) a desktop change near an activation never counts; (f) Mission
     Control (fact 23) at the activation or the decision. Which order macOS posts the desktop change and the
     activation in, for a swipe and for an activation that switches desktops, is not checked ([A]). Only the MacBook:
     a swipe whose activation macOS posts before the desktop change, to a desktop where that app's only window waits
     behind its tab, would open the tab (the exception above); a swipe whose change comes first never does. The
     user's explicit asks win over (b)–(e): a left click near the Dock's edge
     (`AppOpen.mayBeOnDock`: within 160 pt of the edge where its display's usable area is cut off; the window server
     cannot tell, fact 22; build 382 asked it for a smaller Dock window that macOS 27 does not have, so no Dock click
     was ever seen), not during Mission Control, whose item is asked from the Dock process alone on the worker
     (`AXUIElementCopyElementAtPosition` on the Dock's application element, never the system-wide one, fact 8):
     subrole `AXApplicationDockItem` only, matched to a running app by `AXURL` (its bundle path, symbolic links
     resolved; macOS 27.2: a file URL with a trailing slash, e.g. `/System/Applications/Calendar.app/`, and `AXTitle`
     the localized name "Kalender", read 2026-11-05), else `AXTitle`, and only for that app's activation within 3 s;
     ⌘-Tab: the key tap (its own thread, fact 161) also takes `flagsChanged` and notes Tab pressed with ⌘ held, then
     the moment ⌘ is let go (`AppSwitcherWatch`, behind its lock); an activation within 1 s after counts, not within
     0.5 s after an app quit or was hidden. A Dock click on the app already in front sends the app a "reopen" event
     only, so the click itself is followed: that item's app in front 0.4 s later opens its tab. The decision waits
     0.25 s after a Dock click or ⌘-Tab, 0.6 s after anything else (an app's own new window, e.g. Terminal's "New
     Terminal at Folder", is seen first; CenterFrame never closes it). An app's own new window that appears later
     (within 1.5 s after the tab came out: a document, a large PDF, Office) sends the pinned window back behind its
     tab: a new ordinary window in sight, not known at the activation, at least 200 × 120 pt, Accessibility subrole
     `AXStandardWindow` (asked on the worker: no sheet, panel, Get Info, Inspector) and not lying inside the pinned
     window's out frame as CenterFrame placed it (the window server may still show it in the corner then). No public API switches desktops; macOS
     switches itself on activation when "When switching to an application, switch to a Space with open windows for
     the application" is on: read from `AppleSpacesSwitchOnActivate` (global domain) and `workspaces-auto-swoosh`
     (`com.apple.dock`), both absent = on, for the log only (D5: never written). Which of the two keys macOS 27
     really uses is not checked. Every decision for an app that could open a tab (no window in sight, none out) is
     logged at `notice` (persisted): "open: NAME (app N) came to the front by …" / "…; no tab: <exclusion>", "dock:
     click on the Dock item of …" or why not, "open: window N … comes out of its tab, pinned" or why not, "open: app
     N opened its own window M; window W goes back behind its tab". An app that shows a window already, and a click
     near the Dock that names no item, only at `debug`. [A] · Where: App: Tabs/TabFromAnywhere.swift, Tabs/TabOpenWatch.swift,
     System/WindowWorker.swift (`dockItem`, `subrole`), System/WindowServer.swift (`clickTarget`), Keys/KeyTap.swift (`switcherEndedAt`, `closeKeyAt`),
     Tabs/TabLaneController.swift (observers), Tabs/TabReveal.swift (`noteOwnActivation`), Shelf/ShelfMouse.swift
     (`onLeftClick`); Core: AppOpen.swift

## 8. Permissions and signing

91. **The Accessibility grant is tied to the code signature.** Ad-hoc builds get a new signature every build and lose
    the grant; a stable self-signed identity ("CenterFrame Local Signing" in the login keychain, trusted for code
    signing only) keeps it across rebuilds. [A, standard TCC behaviour] ·
    Where: scripts/create-signing-identity.sh, scripts/build-app.sh (`CF_SIGN_IDENTITY`), DECISIONS D1
92. **"Granted but broken" after many reinstalls:** `tccd` answers Accessibility with authValue=2 (allowed, no csreq
    mismatch) while every AX call fails, e.g. `AXWindows` → −25204 or windows without role/frame. The stale state is
    in the AX layer, not TCC; only switching the toggle off and on (or removing and re-adding the app) in System
    Settings clears it. Reinstall rarely; batch changes. [M 2026-10-27] ·
    Where: App: System/AX.swift (`probe`), UI/SetupController.swift, UI/SetupWindow.swift; Core: Setup.swift
93. **The setup Accessibility step must not auto-advance when access already looks fine** (a stuck grant could not be
    fixed from it); auto-advance only after a problem was solved on it, always offer "Open System Settings" with the
    toggle-off-and-on hint. [O 2026-10-27] · Where: App: UI/SetupController.swift (`apply`),
    UI/SetupWindow.swift
94. **macOS 27 renamed the Accessibility list** (German: "Gerätesteuerung und Datenzugriff" under Privacy &
    Security); the deep-link anchor `Privacy_Accessibility` still works. Try both URL forms in order:
    `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`, then
    `…com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility` (same for `Privacy_ScreenCapture`).
    [M 2026-10-27] · Where: App: UI/SetupController.swift (`accessibilityURLs`),
    UI/Shared.swift (`ScreenRecording`)
95. **`AXIsProcessTrustedWithOptions(prompt)` shows macOS's prompt only once per app**; remember that it was asked
    (`didRequestAccessibility`), later open the pane. The grant can change any time without a notification: refresh on
    menu open, `didBecomeActive`, and poll (1 s) while the setup assistant is open; once a tap ran, the tap thread
    also asks every second (fact 160). [A/O] ·
    Where: App: App/AppDelegate.swift (`openSetupIfNeeded`, `becameActive`), App/MenuController.swift
    (`menuNeedsUpdate`), UI/SetupController.swift
96. **No Input Monitoring needed:** the key tap and the mouse (detent) tap work with the Accessibility grant alone;
    Carbon hotkeys need nothing. So the setup has no keyboard step. [O, works on device since 2026-10-25] ·
    Where: App: Keys/KeyTap.swift, Drag/DetentTap.swift, Keys/HotKeyCenter.swift
97. **Screen Recording is optional** (Genie stills and the corner cover). Never prompt implicitly: check with
    `CGPreflightScreenCaptureAccess`, ask with `CGRequestScreenCaptureAccess` only on "Allow…" (macOS shows its dialog
    once, afterwards open the pane). macOS shows a recording indicator and periodic re-confirmations for SCK. Without
    it windows jump. [A] · Where: App: UI/SettingsController.swift, UI/SetupController.swift,
    Motion/WindowAnimator.swift (`isAvailable`), Safety/CornerCover.swift; DECISIONS D3
98. **Reading files can trigger TCC prompts**: the wallpaper file in `~/Desktop` asked for Desktop-folder access and
    blocked the main thread (fact 71). Never touch user files. [O 2026-10-28] · Where: App: Safety/CornerCover.swift
99. **Launch at login via `SMAppService`**; read the status back from macOS (approval given in System Settings shows
    up when the app is active again); Login Items pane: `x-apple.systempreferences:com.apple.LoginItems-Settings.extension`.
    [A] · Where: App: UI/SettingsController.swift (`loginItemsURL`), UI/SettingsWindow.swift
100. **Signing flags:** hardened runtime, no entitlements (`codesign --force --options runtime --timestamp=none`),
     then `codesign --verify --strict`. [A] · Where: scripts/build-app.sh
101. **No self-relaunch** for the broken-grant case (DECISIONS D2 forbids launching processes other than an app for a
     window set): offer Quit and ask the user to reopen. [A] · Where: App: UI/SetupController.swift (`quit`),
     UI/SetupWindow.swift

## 9. App-specific quirks

102. **Safari** keeps at least ~574 pt width (two consistent reads) and **animates its own resize**: its first read
     100 ms after the move was mid-animation and was stored as its "minimum" (it then wrongly went behind a tab).
     Learn a minimum only from plain column placements (not from a reveal, whose size is fact 137, or a hover-grown window; the drop itself
     counts): read after 100 ms; if too big, ask again, wait 450 ms, two reads agreeing within 2 pt; still too big
     but still changing: once more after 450 ms, the last two reads decide; a smaller read later forgets it; tie it
     to the shelf it was learned on. Meanwhile, and when nothing is learned, the window is kept inside its strip
     (fact 5). On the 3008 pt monitor the strip is 624 pt wide (3008 − 16 margin − 1728 frame − 16 gaps, halved),
     so Safari (~574 pt) fits there; what showed as "Safari sticks out" on 2026-11-04 was the release of fact 17.
     [M 2026-10-28] · Where: App: Shelf/ShelfLayout.swift (`learnMinimum`, `settle`);
     Core: MinimumLearning.swift (`decide`, `needsAnotherRead`)
103. **Calendar** has a ~916 pt minimum width; **Spotify** also cannot get as narrow as a side zone; **Mail** and
     Calendar can be up to 2× the strip. Such a window (minimum wider than the strip + 1 pt) goes behind a tab and
     comes out at the standard tab size (SPEC §7: 40 % of the MacBook's width at 4:3, 691 × 518 pt for the 16"),
     raised to its minimum, cut to the usable area beside the lane. Spotify takes its own size when it comes out
     smaller than its minimum: that is not a hand resize (compared with where it landed, not with what was asked).
     [O 2026-10-26] · Where: Core: ShelfStrip.swift (`place`: `tabSize`), TabLane.swift
     (`standardSize`, `revealSize`); App: Shelf/ShelfLayout.swift (`pack`), Shelf/ShelfController.swift
     (`standardTabSize`, `tabWindowSize`, `outFrame`), Shelf/ShelfMouse.swift
104. **QuickTime Player** keeps its aspect ratio (never fills exactly); **System Settings** and **Calculator** are
     size-limited (Calculator fixed size). See fact 5. [O/M 2026-10-26] ·
     Where: App: Keys/WindowCommands.swift; Core: FrameCommands.swift
105. **Finder** is lifted higher when corner-parked (127 vs 107 pt) and its view modes give different minimum sizes.
     [M 2026-10-28; A for view modes] · Where: Core: HidingSpot.swift (`cornerLift`)
106. **TextEdit** comes back from the MacBook 10 pt narrower than asked (fact 4). [M 2026-10-26] ·
     Where: App: System/WindowWorker.swift (`snap`)
107. **Mail** saves and restores its window at the parked position across a restart (fact 72). [O 2026-10-28] ·
     Where: Core: StrayWindows.swift
108. **Apple Music mini player:** switch via its own menu item, found by exact title (normalized: lowercase, no
     spaces, dashes, NBSP, "…" or dots): open "Switch to MiniPlayer" / "Zum MiniPlayer wechseln" / "Open MiniPlayer" /
     "MiniPlayer öffnen"; close "Switch from MiniPlayer" / "Vom MiniPlayer wechseln" / "Aus MiniPlayer wechseln" /
     "Close MiniPlayer" / "MiniPlayer schließen"; a bare "MiniPlayer" item only as a toggle when no explicit item
     exists; ignore "on top", settings and "when minimized" items. Music shows the switch-back item only in
     mini-player mode. While mini, the app hides the big window itself. Give the app 600 ms to show the other window.
     The mini player is the app's front window after the switch if it is another window, at most 700 × 700 pt
     (`MiniPlayer.canBeMiniPlayer`). Only a mini player CenterFrame opened is switched back; after a restart none
     is. The German titles are the apps' own strings (CenterFrame
     itself is English only). [O 2026-10-26, titles checked against the apps' own EN/DE strings] ·
     Where: Core: MiniPlayer.swift; App: MiniPlayer/MiniPlayers.swift, System/WindowWorker.swift
109. **Spotify 1.3 has no menu item, no shortcut and no accessible button for its Miniplayer**, so it cannot be
     switched with public API (this supersedes the 2026-10-26 claim that Spotify 1.3.6's menu titles were verified).
     Spotify's playback menu ("Wiedergabe") IS accessible although its web content has no AX tree. Its titles stay in
     the list so a version with an item works. [O 2026-10-28/29] · Where: Core: MiniPlayer.swift;
     App: MiniPlayer/MiniPlayers.swift
110. **Apps reopen their windows a moment after launch** (rescue at +2 s and +6 s after `didLaunchApplication`).
     [O 2026-10-28] · Where: App: App/AppDelegate.swift (`observeSystem`)
111. **Window titles can be meaningless** (1–2 characters like "-"): show the app name instead (a title needs at
     least 3 characters). [O 2026-10-27] · Where: App: Tabs/SideTabPanel.swift (`face`)
112. **App classes for a manual device pass** (from the old E2E matrix; results never recorded in the repo): Finder,
     Safari, TextEdit, Notes, Calendar, QuickTime, Spotify, Terminal, Mail; Calculator (fixed size), VS Code
     (Electron), Chrome (Chromium), Ghostty (resize steps), Home/Stocks (Catalyst), Freeform (SwiftUI), Preview; a
     window starting on the MacBook; a minimized window (F3 must leave it alone). Native full screen skipped on
     purpose. [A]

## 10. Build and toolchain

113. **macOS 27 with only the Command Line Tools:** `swift test` needs the Testing framework path
     (`-Xswiftc -F/Library/Developer/CommandLineTools/Library/Developer/Frameworks`), the Testing macro plug-in path
     (`-plugin-path …/CommandLineTools/usr/lib/swift/host/plugins/testing`; without it the build fails at random with
     "plugin for module 'TestingMacros' not found"), and rpaths to that Frameworks folder and to
     `…/CommandLineTools/Library/Developer/usr/lib`. [M 2026-10-27] · Where: scripts/test.sh
114. **CLT alone cannot build a universal binary** (needs Xcode's build system): build the host arch (`uname -m`)
     unless `CF_ARCHS` is set; CI (macos-26, Xcode) builds arm64 + x86_64. The same macro plug-in gap is why there is
     no SwiftUI (DECISIONS D1). [M 2026-10-24] · Where: scripts/build-app.sh
115. **The app target only exists on macOS** (`#if os(macOS)` in Package.swift); Core builds and tests on Linux
     (`swift:6.1` container). [A, design] · Where: Package.swift, .github/workflows/ci.yml
116. **Swift 6 strict concurrency vs SDK:** `SCShareableContent` is not `Sendable` in the CI SDK →
     `@preconcurrency import ScreenCaptureKit`. The CI compiler timed out type-checking one long test expression →
     split such expressions. [M 2026-10-27, CI] · Where: App: Motion/WindowAnimator.swift,
     Safety/CornerCover.swift (since 2026-11-05: it takes the shared list from System/ShareableContent.swift)
117. (removed, see For later)
118. **Unified log levels:** debug lines are not kept; events that must be readable after a restart or in release
     builds (taps installed/refused/disabled, trust changes, hide/reveal, desktop hop, Genie timeouts) log at
     `.notice`. Watch: `log stream --predicate 'subsystem == "io.github.simbal21.CenterFrame"' --level debug`; one area
     only with `&& category == "safety"` (drag, shelf, tabs, safety, keys, app, config, windowSets, displays, ax).
     [O 2026-10-26] · Where: App: System/Log.swift
119. (removed, see For later)
120. **`check-no-network.sh` must run on bash 3.2 + BSD grep** (macOS) as well as Linux. [M CI] ·
     Where: scripts/check-no-network.sh, .github/workflows/ci.yml
121. **Developer switches:** `CF_CONFIG_DIR` points the app at another config folder (tests, snapshots);
     `open … --args -CFShowSetup YES` forces the setup assistant. [A] · Where: App: System/ConfigStore.swift,
     App/AppDelegate.swift (`openSetupIfNeeded`)

## 11. AppKit panels, menu bar and app lifecycle

122. **Accessory app:** `setActivationPolicy(.accessory)` + `LSUIElement` = no Dock icon. macOS may decline to
     activate it (no click), so its own windows (Settings, setup) need `orderFrontRegardless()` after `activate()`.
     `NSApplication` holds its delegate weakly: keep it in a global. [O 2026-10-27] · Where: App:
     App/main.swift, UI/Controls.swift (`AppWindow.present`)
123. **Non-activating panels** (`[.borderless, .nonactivatingPanel]`) take clicks without activating CenterFrame; tabs,
     overlay and drop box return `canBecomeKey = false`. A key-able one would need `canBecomeKey = true` and
     `becomesKeyOnlyIfNeeded = false` (then arrows/Return/Esc reach it while the front app stays in front); only the
     group name field is one (fact 143). [A/O] · Where: App: Tabs/SideTabPanel.swift, Tabs/GroupFanPanel.swift, Drag/Overlay.swift, Drag/DropBox.swift, Tabs/GroupRename.swift
124. **Once a panel ignores the mouse no exit event comes**: forget the hover state yourself when switching
     `ignoresMouseEvents`. A panel that appears under a resting mouse gets its `mouseEntered` (on the next move) as if
     the mouse had come onto it: a tab made from the drop box opened its window straight away (device 2026-11-04).
     Such a tab waits until the mouse has left it (its exit, or a mouse move seen outside it).
     [O 2026-10-28; O 2026-11-04] · Where: App: Tabs/SideTabPanel.swift (`setTuck`, `waitForExit`),
     Tabs/TabLaneController.swift (`refresh`, `mouseMoved`)
125. **Menu:** rebuild on every open (displays change); `NSMenuItem.subtitle` (macOS 14.4+) gives the native grey
     second line that follows highlight and appearance. Display headings are real section headers
     (`NSMenuItem.sectionHeader(title:)`, macOS 14+), not enabled items made to look like headings (a hidden click
     target; design review 2026-11-04). Pictures only on warnings, fact 163. [O 2026-10-26/27; A for the section header] ·
     Where: App: App/MenuController.swift (`addSection`)
126. **CGColors do not follow appearance changes** (light/dark) nor accent-colour changes: re-resolve them on
     appearance change (`updateLayer` or `viewDidChangeEffectiveAppearance` with
     `performAsCurrentDrawingAppearance`) and on `NSColor.systemColorsDidChangeNotification`; or draw in `draw(_:)`,
     which resolves dynamic colours at draw time. Increase Contrast changes come as
     `NSWorkspace.accessibilityDisplayOptionsDidChangeNotification`. [A] · Where: App: UI/Controls.swift (`Panel`),
     Drag/DropBox.swift, Drag/Overlay.swift, Tabs/TabFace.swift, UI/SetupPictures.swift, UI/InfoRow.swift (`KeyCaps`)
127. **Tucked tabs like the Dock:** slide entirely past the outer edge; where another display lies beyond that edge,
     fade to alpha 0 in place (click-through, no shadow) instead, or it shows on the neighbour. A 4 pt sliver kept
     "for safety" showed as a visible strip. Mouse at the edge (any point along the visible height, 2 pt band, 150 ms
     rest) calls them back; away for 300 ms sends them away. [O 2026-10-28] ·
     Where: App: Tabs/TabTucker.swift, Tabs/SideTabPanel.swift (`setTuck`); Core: TabAutoHide.swift
128. **A Dock on the side shrinks the visible frame by its width; a Dock that hides itself by only a few points.**
     So the tab lane and the drop box are placed from `visibleFrame` (a Dock on that side is never covered), and the
     edge band that calls tucked tabs back moves to the Dock's inner edge only when the inset is ≥ 10 pt (else the
     mouse at the very edge would have to find a band 4 pt inside it). [A, design review 2026-11-04; check the
     hidden-Dock inset on the device] · Where: Core: TabLane.swift (`lane`), TabsOnly.swift (`dropBox`),
     TabAutoHide.swift (`edgeTrigger`)
129. **Settings in the style of Apple's apps:** `NSTabViewController` with `tabStyle = .toolbar` as the window's content
     view controller makes the toolbar pane buttons; `toolbarStyle = .preference` centres them. The window title is
     set to the pane's name, and the window is sized to the selected pane by hand (measured twice: wrapping labels
     report their height only after a layout at the final width). A wrapping `NSTextField` came out one line short
     when its text only just did not fit: `WrappingLabel` asks its cell for the height at its width. Wrapping labels also hyphenate on
     their own ("Mac-Book", "Center-Frame"): `WrappingLabel` sets its text with a paragraph style that has
     `hyphenationFactor = 0` and `usesDefaultHyphenation = false`. [M 2026-11-04 and 2026-11-05, off-screen render] · Where: App: UI/SettingsWindow.swift, UI/Controls.swift (`WrappingLabel`)
130. **App icon without Xcode:** `iconutil` (Command Line Tools) turns an `.iconset` of PNGs into `.icns`; the PNGs are
     drawn by a Swift script run with `swift` (interpreted, AppKit available). The `.icns` is checked in, so a build
     never needs the script. [M 2026-11-04] · Where: scripts/make-icon.sh, scripts/make-icon.swift,
     scripts/build-app.sh, Resources/Info.plist (`CFBundleIconFile`)

141. **A panel that joins all Spaces does not slide with the desktop; one that stays on its Space does.** When macOS
     switches desktops it slides the whole desktop sideways, panels without `.canJoinAllSpaces` included; an
     all-Spaces panel stays put, and `activeSpaceDidChangeNotification` arrives only after the slide. A group tab
     that joined all Spaces with the MacBook alone (members may live on different desktops) was ordered out and in on
     that notice: it stood still while the window tabs slid away, and came back half a second after them (maintainer,
     2026-11-05). So a group tab follows the window tabs' rule: with a second display every tab panel joins all
     Spaces; with the MacBook alone a group stands as one panel per desktop its members' tabs would stand on
     (`TabDisplays.panelDesk`: the window's desktop when seen, else where its group tab was first ordered in, else the
     active one), never ordered out, its fan panel without `.canJoinAllSpaces` too. Its members are sorted onto their
     desktops again on every Space change (and 300 ms later, fact 32); the watchdog counts a member like a window's
     tab (`ownDesktopReachable`). [A; the old behaviour O 2026-11-05] · Where: App: Tabs/TabPanelDesktops.swift
     (`standsHere`, `orderIn`, `noteOrderedHere`), Tabs/TabLaneController.swift (`freshKey`, `makeItems`),
     Tabs/TabDesktops.swift (`groupDesk`, `notePlacedHere`), Tabs/TabReachability.swift; Core: TabDisplays.swift
     (`panelDesk`)
142. **Many panels moved per frame lag; layers inside one panel do not.** Every `setFrame` of a panel is a window-server
     transaction; the old tab-stack fan moved one panel per tab on every display-link frame and stuttered (maintainer,
     2026-11-05: "ultra laggy"). A group's fan is ONE borderless panel placed once (its frame covers group tab and
     members); the members are layer-backed subviews whose views stand at their final frames, and the motion is
     additive Core Animation (`position` from the group tab's middle to zero, a `CASpringAnimation`, plus `opacity`)
     run by the render server. Additive animations leave the model values alone, so AppKit's layout never fights
     them and hit-testing per member is right from the first frame. The fan is ordered directly below its group tab
     (`order(.below, relativeTo:)` after the group tab's `orderFrontRegardless`; works for CenterFrame's own panels
     at one level without activating it, as the old stacks did), so members come out from behind it. Check on the
     device: that the behind-window material of each member follows the animated layer smoothly. The outline that
     holds the members together is a layer in the same panel (the panel is 4 pt larger all round for it), animated
     on the same spring (`bounds` and `position`). The lane's other tabs that make room for the fan are their own
     panels: only those in the way move (`TabGroupFan.makeRoom`), each with one spring (`FrameMotion`), usually one
     to three, like a reorder. [A] · Where: App: Tabs/GroupFanPanel.swift, Tabs/FanBracket.swift,
     Tabs/TabGroupFans.swift (`makeRoom`); Core: TabGroupFan.swift
143. **A non-activating panel can take the keyboard**: `canBecomeKey` true, `becomesKeyOnlyIfNeeded` false,
     `makeKeyAndOrderFront` and the text field as first responder: typing reaches the field while the app in front
     stays in front (CenterFrame is not activated). Its `didResignKey` ends the edit; so does a global mouse-down
     (global monitors never see CenterFrame's own windows, so any such click is elsewhere), a Space change, or a fan
     or tab being used: a field left open would otherwise hold the keyboard. The panel is ordered out (no CenterFrame
     window stays key) and, after Return or Esc, the app that was in front is activated again. Used only by the group
     name field. [A, check on the device] · Where: App: Tabs/GroupRename.swift
144. **An app's icon colour and category, locally**: `NSRunningApplication.icon` → `cgImage(forProposedRect:)`, drawn
     into a 32 × 32 8-bit RGBA premultiplied sRGB `CGContext` (a known pixel format for the Core's `IconColor`).
     `LSApplicationCategoryType` is read from `Contents/Info.plist` as a plain file with `PropertyListSerialization`,
     never through `Bundle(url:)` (which can load code and is banned by `check-no-network.sh`, D2). Many apps declare
     no category; the name then falls back to the app names. [A] · Where: App: Tabs/TabGroupLook.swift;
     Core: TabGroupLook.swift

## 12. Sleep, lock and displays coming and going

131. **"Not on screen" is no proof that a parked window is on another desktop.** Device log 2026-11-04 (wake,
     MacBook 16" + monitor, tabs in the MacBook's left lane, windows parked at 1727, 1116): right after wake, in
     own-desktop mode, four windows parked in the MacBook's corner on the active desktop were all reported not on
     screen (`kCGWindowIsOnscreen` false) → "window … is on another desktop; no panel made here" ×4 → the watchdog
     brought them back 2.2 s later ("invariant: … hidden without a visible tab"). Earlier that day a parked window
     on the same desktop did answer "on screen" (a hover needed no desktop hop), and one hop's self-check
     answered "not on screen". So for a parked window only a "yes" counts: its desktop is the
     one it was last seen on together with its tab panel (both on the active desktop), and in doubt its tab is made
     on the active desktop. [O 2026-11-04] · Where: App: Tabs/TabDesktops.swift (`membership`, `noteSeenHere`),
     Tabs/TabLaneController.swift (`refresh`), Tabs/TabPanelDesktops.swift (`orderIn`), Tabs/TabReachability.swift, Tabs/TabActions.swift
     (`bringHere`); Core: TabDisplays.swift (`membership`, `makesPanelHere`, `ownDesktopReachable`)
132. **On wake a monitor can vanish for a few seconds.** The same log: monitor gone ("mode changes to
     own desktop; panels made again"), back ("mode changes to every desktop"), 2.3 s; meanwhile the
     panels were made again for the wrong mode, the watchdog released the four tab windows and the record forgot
     them ("record: window … is gone, on screen or no longer on its shelf"). So: sleep (`willSleep`/`didWake`),
     display sleep (`screensDidSleep`/`screensDidWake`), the lock screen (fact 133), another session
     (`sessionDidResignActive`/`BecomeActive`) and display changes count as under way until over, plus 5 s (wake,
     unlock, session) or 3 s after the last display change (at most 20 s of flicker; changes under 10 s apart are
     one burst, so a periodically blinking cable cannot keep things under way); nothing is given up
     meanwhile and everything is checked again after. While only displays change the watchdog pauses rather than
     starting over (Core: `HiddenWindowWatchdog.pause`, `SystemCalm.isDisplayOnlyUnrest`). [O 2026-11-04] · Where: App: System/SystemTransitions.swift,
     App/AppDelegate.swift (`calmAgain`), Safety/HiddenWindowGuard.swift, Shelf/ShelfLayout.swift (`giveUpIfGone`,
     `pruneLeavers`), Shelf/ShelfMovedElsewhere.swift, Safety/StrayRescue.swift; Core: SystemCalm.swift
133. **The lock screen has no NSWorkspace notification.** macOS posts `com.apple.screenIsLocked` and
     `com.apple.screenIsUnlocked` to every app through `DistributedNotificationCenter` (names undocumented, used by
     many apps; observing a notification is no private call, D6). A missed "unlocked" is found every 5 s through
     `CGSessionCopyCurrentDictionary()` (public; the key `CGSSessionScreenIsLocked` is undocumented, a missing key
     counts as unlocked) and `kCGSessionOnConsoleKey` (documented) for another session; `CGDisplayIsAsleep` for a
     missed display wake. The polls only end a state, never start one (right after its notification macOS may not
     report it yet). [A] · Where: App: System/SystemTransitions.swift (`observe`, `pollSession`)
134. **System uptime stands still while the Mac sleeps.** The calm clocks use it, so a sleep never counts as calm
     time; a "will sleep" without "did wake" ends after 30 s of uptime (the Mac is awake once CenterFrame's timer
     runs). [A] · Where: Core: SystemCalm.swift (`expire`, `maxSleepWithoutWake`)
135. **macOS moves the windows of a vanished display onto the remaining ones**, and often back when it reconnects:
     visible shelf windows land on the MacBook, parked ones can show there as a bare title bar until they are
     carried into the MacBook's hiding spot. That move is no "moved by something else" while things are under way;
     a column window that is not on its strip then stays a member and is put back by the layout once calm.
     [A, from fact 61 and the 2026-11-04 log] · Where: App: Shelf/ShelfMovedElsewhere.swift, Shelf/ShelfLayout.swift
     (`pruneLeavers`), Shelf/ShelfCarry.swift
136. **Started while locked or with sleeping displays, an app is told nothing about it**, and Accessibility answers
     with no usable windows meanwhile (window moves fail too). Device log 2026-11-05: installed while the Mac
     was locked → 5 of 5 launch checks "trusted but broken", a hidden Spotify window not brought back on quit;
     after unlocking "accessibility working" without any change in System Settings. So the state is read
     once at launch (`CGDisplayIsAsleep`, `CGSessionCopyCurrentDictionary`) and the access check waits for calm.
     [A] · Where: App: System/SystemTransitions.swift (`readStateAtLaunch`), App/AppDelegate.swift
     (`confirmAccessAtLaunch`)
140. **A window on another desktop: the window server knows its frame, Accessibility does not hand it out.**
     Device log 2026-11-05: quit brought four tab windows back on the MacBook (alone, own-desktop tabs);
     the relaunch a second later found them in CGWindowList with their bounds but `kCGWindowIsOnscreen` false (the user
     was on another desktop) and logged nothing of the record pass: the only silent way through it was the app's
     `AXWindows` not listing the window. Once the user was on their desktop (first window move there) two
     of them rejoined 20 s later, late only because each failed lookup had grown the back-off to 30 s; the user had
     meanwhile moved or re-tabbed the other two by hand. Also: quitting had put them neither at their card (staggered
     one title bar per lane) nor at its size (Spotify 800 × 600, Calendar 900 × 518 for 691 × 518 asked). So the
     record keeps where quitting really left a window (`returnedOnQuit`, read from the window server only after every
     hidden and owed window is back, capped at 0.2 s, so reading never costs a return), and a window in sight that is
     not on screen waits without asking Accessibility (no back-off), tried again on every desktop change (both passes
     forced, so a lookup that failed too early sets no back-off) and by the backstop; an Accessibility move would
     carry it to the active desktop anyway (fact 58).
     [O 2026-11-05 for the log; A for the reading of the silent path] · Where: App: Safety/ShelfRecordStore.swift
     (`resumePass`, `desktopChanged`), Safety/QuitReturns.swift (`returnHiddenWindows`, `bringAllBackNow`),
     App/AppDelegate.swift (`observeSystem`); Core: ShelfRecord.swift (`ShelfRelaunch.decide`, `returnedOnQuit`)


## 13. macOS 27 (research pass 2026-11-05; the maintainer runs 27.2)

macOS 27 has WindowServer/GPU problems of its own; these facts are where CenterFrame must not add risk.
None of them is measured on the maintainer's Mac yet (see Open).

160. **An active event tap that outlives a revoked Accessibility grant can freeze keyboard and mouse Mac-wide on
     macOS 27**, with no `tapDisabled` event first; only a forced restart helped (Apple forum, FB24619068:
     https://developer.apple.com/forums/thread/844416). Both CenterFrame taps are active (`.defaultTap`). So the tap
     thread asks `AXIsProcessTrusted()` on a timer (every second while System Settings is open, where the grant is taken away;
     else every 5 s, 30 s while the user is away; on that thread, so a busy main thread cannot
     delay it) and on "no" disables, removes and invalidates every tap at once. Every change it sees goes to the main
     actor's `ensureKeysRunning` (read the permission, start what is missing, apply the bindings). The model calls
     the permission gone only after two "no" answers at least 0.9 s apart (fact 13: bad answers after login or wake),
     then `trustLost` (tabs stop, Carbon hotkeys take over); after a single "no" the taps start again as soon as
     the answer is yes. `EventTap.start` asks `AXIsProcessTrusted()` itself and never creates a tap on "no". The
     300 s backstop runs `ensureKeysRunning` too, so a removed tap cannot stay removed. The distributed
     notice `com.apple.accessibility.api` (undocumented) only triggers an extra check, at once and 0.5 s later; it
     is never trusted alone. When the permission is back the same check reports it and `trustGained` starts the
     taps again. Log (category `app`): "accessibility gone while the … tap ran …: stopping the taps at once",
     "accessibility back/gone (seen on the tap thread, …)". Cost: one wakeup a second (fact 33).
     [A, forum report; not reproduced here] · Where: App: System/EventTap.swift (`TapThread.checkTrust`),
     App/AppDelegate.swift (`observeSystem`, `stopTaps`)
161. **The event taps run on their own thread with its own run loop**, not the main run loop: every key press and
     mouse drag on the whole Mac waits for a tap's answer, and fact 38 showed the detent tap timing out while the
     main thread was busy. The callbacks never touch main-actor state: they read lock-protected (`OSAllocatedUnfairLock`)
     plain values the main actor publishes — the drag controller's gesture, mouse-down point, displays, zones and
     edge-tiling switch (`DragSnapshot`, on every change of the gesture), the model's trust, setup pause, frame /
     managed display, focus-mode switch and screens (`KeyTapContext`, on every change of the state behind them) —
     decide with pure Core functions (`DragSnapshot.detent`, `takesF3`, `KeyTapDecision.decide`, `SwallowedKeys`),
     ask the window server where needed (Mission Control, the top window, the front app), and send the action to the
     main actor afterwards. Mouse-down and mouse-up clear the published gesture on the tap thread at once, and the tap
     keeps where the mouse went down last: a snapshot whose mouse-down point differs (the main actor a gesture
     behind) is ignored by the detent and by F3 (`DragSnapshot.isFor`; both sides take the CGEvent location, so the
     points match exactly) [A]. The front app comes from `didActivateApplication` on the main actor, not from
     AppKit on the tap thread. `tapDisabledByTimeout`/`ByUserInput` are re-enabled on the tap thread. On
     quit the taps stop first, then the thread ends. Behaviour is meant to be identical (F3 key codes 160/99
     swallowed in pairs, ⌃⇧F3 via the tap, Carbon hotkeys unchanged); one difference: F3 during a move now decides
     from the pointer at the key press, not the last drag event.
     [A, design 2026-11-05] · Where: App: System/EventTap.swift (`EventTap`, `TapThread`), Keys/KeyTap.swift,
     Drag/DetentTap.swift, Drag/DragController.swift (`publishDetent`), App/AppModel.swift (`keyTapContext`),
     System/MissionControl.swift; Core: TapState.swift
162. **`SCShareableContent` enumerates every window on the Mac** on each call; a tab switch asked up to three times
     (still, drawn-yet probe, corner cover). One list now serves every capture for a second
     (`ShareableContent.current`); concurrent captures share one request (a caller whose need it does not meet asks
     again); a list that lacks the window or display asked for is fetched again at once; a desktop change drops the
     list, and a list asked for before it is never kept or handed out (on-screen flags, which the corner cover
     reads, changed). The corner cover keeps its display filter with only the wallpaper windows
     (`SCContentFilter(display:including:)`): macOS 27 may show a new dialog for full-display captures that bypass
     the system picker (research 2026-11-05, source not recorded); a single-window filter on the wallpaper window
     might avoid it, but whether it captures the wallpaper (and not a wrong colour) is unverified, so it was not
     switched (see Open). [A] · Where: App: System/ShareableContent.swift, Motion/WindowAnimator.swift (`capture`,
     `WindowProbe.make`), Safety/CornerCover.swift (`wallpaperStill`)
163. **Apps linked against the macOS 27 SDK get menu item images hidden by default**: AppKit decides
     (`NSMenuItem.preferredImageVisibility`, default `.automatic`, "will typically hide images"; NSMenuItem.h, macOS
     27 SDK). Like Apple's own menu-bar menus, CenterFrame shows a picture only where it carries meaning (a switch and its
     state, `MenuBadge`; warnings, something to fix) and sets `.visible` there (`NSMenuItem.showSymbol`); every other item has none, on every
     macOS version. The tab context menus (app icons beside window names) are not yet decided. [A, SDK header] ·
     Where: App: App/MenuController.swift, WindowSets/WindowSets.swift
164. **macOS 27 window corners are uniformly 20 pt** (research 2026-11-05, source not recorded): the stack highlight
     ring is 23 (20 + the 3 pt it stands outside the window), the drop box and the zone outlines 20, a still's
     square corners are cut at 20. [A] · Where: App: Motion/WindowAnimator.swift (`showHighlight`, `cornerRadius`),
     Drag/DropBox.swift, Drag/Overlay.swift
165. **Menu-bar managers (Bartender, Ice, Hidden Bar) are broken on macOS 27**, and on the notched MacBook macOS 27
     puts menu-bar items that don't fit behind its own overflow arrow, where CenterFrame's status icon can end up
     (research 2026-11-05, source not recorded). Without the icon the menu is out of reach; ⌃⌥⌘0 (bring all back)
     still works. [A] · Where: App: App/MenuController.swift, App/StatusIcon.swift
166. **The window server's bounds can be transformed for seconds; Accessibility's frame is the window's own.** Device
     log 2026-11-05 (macOS 27.2, MacBook alone, install of build 379): three windows still in the hiding corner
     (Accessibility and, later, the window server: x 1727, real size) were read by `CGWindowListCopyWindowInfo` at quit
     about 95 % of their size and shifted up-left into sight (e.g. 800 × 600 at 1727,967 read as 762 × 572 at
     1655,853), and differently again 3 s later. Quit took them for "on screen already" and left them hidden; the
     relaunch took them for "moved" and forgot their tabs. Cause not seen (a desktop or system animation is likely).
     The likely cause is the scaled window layout of Mission Control or of the Space-switch gesture: in the session of
     the device log 2026-11-05 the list again showed tiny, shifted bounds (Ghostty 57 × 18 at 1656,919, Mail
     598 × 320 at 19,618, Spotify 425 × 319 at 1202,630) while the user was very likely in Mission Control or
     swiping between desktops (not proven).
     So: whether a window is out of sight, and where quitting left it, is read through Accessibility; a decision from
     the window server's view alone never forgets a window (`ShelfRelaunch.unconfirmed`); the stray rescue also runs
     after every desktop change, for windows Accessibility could not reach from the desktop before (fact 140).
     The same log: two group members rejoined their shelf from the record and left it again
     at the first layout without a line, while the two single tabs went behind their tabs; their group dissolved with
     them. Only a window-server check (on screen, fact 131; bounds) or a destroyed element (fact 16) could do that
     silently. So a window back from the record is judged at its first layout by its own frame (`rejoined`,
     `ShelfStrip.leaving`, `rejoinedLeaves`), a shelved window in sight whose element is destroyed while the window
     lives on is looked up again by its number and keeps its shelf, tab and group, and every way off a shelf is logged
     with its reason ("leaves its shelf: …"). [D] ·
     Where: App: Safety/HiddenWindows.swift (`bringOnScreen`), Safety/QuitReturns.swift, Safety/ShelfRecordStore.swift,
     Safety/StrayRescue.swift (`windowDestroyed`), Shelf/ShelfLayout.swift (`pruneLeavers`, `lookUp`),
     App/AppDelegate.swift; Core: ShelfRecord.swift, ShelfStrip.swift (`leaving`, `rejoinedLeaves`)

---

## Open

Known unknowns. Reports are welcome.

- **Hiding spot on macOS 27.2** (facts 67–69): measured on 27.0; not measured again with windows parked at their real size.
- **`didChangeScreenParameters` frequency:** each notice makes things under way for 3 s. Whether some displays send it
  without a real change is unknown; the log says what changed.
- **Power Nap / dark wake:** whether timers run between "will sleep" and "did wake" is not verified.
- **Full screen by size** (fact 26): a zoomed window on a display without menu bar and Dock counts as full screen too.
  Split View is not detected.
- **Two displays:** choosing a desktop by right-click and the desktop jump have never been tried on a device.
- **Not run at all:** macOS 14 to 26, Intel Macs, more than one external monitor.

## For later (v2)

Facts from removed features, kept for when they come back. Their old code is not part of this repository.

- **117. SwiftUI windows:** `NSHostingController.sizingOptions` `[]` for resizable windows, `[.preferredContentSize]`
  for fixed ones; letting SwiftUI drive a resizable window's size logged "layoutSubtreeIfNeeded on a view which is
  already being laid out". [O 2026-10-25]
- **119. Release-binary marker check:** build-app.sh refused a release binary containing the string "debug driver
  watching" (only string literals end up in the binary, not doc comments). Bring it back if debug-only code returns.
  [A]
- **Tiling follower (fn⌃F/C, fn⌃←→, title-bar double-click):** let macOS animate, poll 80 ms × 10 until moved and
  settled; a window that did not move was not tiled; macOS 15+ only; skip full screen; one follow per window; macOS
  keeps its own "return to previous size"; ⌃← (Space switch) leaves the window unchanged; Apple tiles match within
  12 pt, fill within 24 pt. The fn flag on arrows (fact 50) mattered here.
- **Classic edge-drag snapping:** off automatically while macOS edge tiling is on (both react to the same drag).
- **Shortcut recorder:** a Carbon hotkey swallows the key before the recorder sees it → unregister all while
  recording; the key tap hands keys to the recorder only while CenterFrame is active, so a stray recorder never
  swallows F3 system-wide; stop it on window close, app deactivate, window losing key.
- **Widgets / media controls:** Chromium/Electron/CEF apps build their AX tree only when asked: set
  `AXManualAccessibility = true` once per pid (detect by `Contents/Frameworks` names: Electron Framework, Chromium
  Embedded Framework, Chrome/Brave/Edge Framework); bounded AX tree walk (depth 30, 1500 nodes, 2 s); a slow app got
  at most 0.6 s for its whole menu bar; paused players often drop the track from the window title; an app needs
  ~350 ms to show a new playback state; cover art from one still per track, 3 retries.
- **Live mini cards (SCK streams):** macOS ends streams on window close, permission change or sleep → restart;
  start/stop can hang → timeout + backoff; keep the shown IOSurface until the next frame or SCK reuses it; pause on
  display sleep / inactive session; 3 fps default. Withdrawn after one day (against D4).
- **Focus glass:** `.fullScreenUI` material is deprecated → `.underWindowBackground`; step aside at once on
  `activeSpaceDidChange` (Space change / Mission Control).
- **Shelf switcher / magnifier:** a non-activating key-able panel (fact 123); the magnifier reused the single global monitor with
  `flagsChanged`.
- **Auto-park:** "used" = app activation; one-shot timer aimed at the next deadline (30 s floor, 300 s cap, 10 %
  tolerance); minimized windows still appear in the window server's on-screen list → AX has the last word.
- **Take Along:** run before any layout on display removal, so a vanished monitor's windows are not released.
- **Geometry adoption at launch:** retried every 0.5 s (20×; earlier 1.5 s × 6) because AX answers badly right after
  launch (fact 13).
- **Peek:** a window pushed past the edge keeps up to 40 pt visible (fact 67); that sliver was the peek. Now
  "behind a tab".
- **Still picture beside a tab whose window is on another desktop:** hover showed the kept picture instead of moving
  the window (fact 55). Removed (D4).
- **Monitor reassignment / aliases / export-import:** never reassign the built-in display; identical monitors keyed
  by UUID/position (fact 59 stays).
- **E2E self-test / DebugDriver:** synthetic mouse events need click state and movement deltas; synthetic arrow keys
  need fn/numeric-pad flags; only click when the window server shows the test window topmost at that point
  (title-bar grabs within its top 40 pt); never click System Settings, the Dock, Control Center, the login window or
  security prompts; synthetic keys only while the app under test is frontmost; compiled only with `CF_E2E_BUILD=1`.
  The app list is fact 112.
- **Localization:** a build without `.lproj` folders (`swift run`) shows the English keys.
- **Stack bars** (titled panels over back cards): removed, not in SPEC; a back card is told apart by its own 44 pt
  title band.
