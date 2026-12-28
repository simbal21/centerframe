# CenterFrame specification

Version 3, 2026-11-04. Rewritten from the code and the maintainer's decisions of 2026-11-04.
Everything not described here is out of scope. Ideas for later are in the last section.

## The idea

A big external monitor becomes a second MacBook screen. In its middle sits a **frame** exactly the size of the
MacBook's screen, in millimetres: you work there as on the laptop. What you don't need right now goes **aside**: onto a **shelf**
beside the frame, or behind a **tab** at the screen edge that brings the window back when you point at it.
**F3** moves the front window between the frame and the MacBook. Without a monitor the MacBook keeps the tabs.

Principles: real windows only (CenterFrame never draws a fake version of another app's window), 100 % local,
work with macOS instead of against it, never lose a window.

## Terms

| Term | Meaning |
|---|---|
| Managed display | A display CenterFrame was switched on for. Unknown monitors are left alone. |
| Frame | The MacBook-sized area in the middle of a managed monitor. |
| Side zone / strip | The area left and right of the frame, full usable height. One shelf per side. |
| Shelf | Windows parked in a strip, as real, resized windows. |
| Tab | A small panel at the screen edge standing for a window that waits out of sight. |
| Lane | The 48 pt column near the outer edge where tabs stand. |
| Group | Several tabs of one lane shown as one tab; hovering it fans its tabs out (§7 "Groups"). |
| Hiding spot | Bottom-right corner of the display, where a window behind a tab waits (see MACOS.md §6). |

All sizes are in points (pt), times in seconds (s) or milliseconds (ms).

---

## 1. App shell

- Menu bar app: menu bar icon, no Dock icon (`LSUIElement`, accessory policy). English only. CenterFrame never
  takes the keyboard focus from the app you work in (its tabs and overlays don't activate it); only its own Settings
  and Setup windows and the About panel come to the front, when you open them.
- **App icon and version**: a drawn app icon (a monitor whose screen holds a MacBook-shaped frame and a shelf on each
  side; `scripts/make-icon.sh`, checked in as `Resources/AppIcon.icns`); version 1.1, build number = commit count.
- **Menu bar icon** (a template image: a monitor with the frame and a shelf on each side): the frame alone, without
  the shelves, while focus mode is on; the warning triangle whenever Accessibility is missing (its
  tooltip says how many windows are out of sight, if any).
- **Menu** (rebuilt on every open):
  - switches look like those of Apple's Wi-Fi and Sound menus: a round badge with a symbol, in the accent colour while
    on, grey while off (VoiceOver says "on" or "off");
  - **Display(s)**: one switch per connected display, left to right: its name, and a grey second line with what
    CenterFrame does there ("Frame, shelves and tabs", "Tabs on the left", "Off"; with more than one display also its
    position and "main display"). It switches CenterFrame on or off there, a monitor never set up gets the defaults. For the
    MacBook also the switch **Frame on the MacBook** (off by default, only while the MacBook is on), and for a display that is on but
    can't have a frame a line why ("Open the MacBook's lid once, or pick your MacBook model", "This display is too
    small for a frame"). While the config file can't be read the switches are disabled;
  - **Windows**: the switch **Focus Mode** ⌃⇧F3 (disabled while no display has a shelf and focus mode is off), **Window Sets** ▸,
    **Bring All Windows Back** ⌃⌥⌘0 (disabled while nothing is out of sight; the shortcut always works);
  - **Settings…** ⌘,, **Setup Assistant…**, **About CenterFrame** (the standard About panel: icon, version, build, the
    privacy line), **Quit CenterFrame** ⌘Q;
  - a warning line when Accessibility is missing (and how many windows are out of sight; their tabs are removed
    until access is back), the key tap is not running (then F3, ⇧F3 and ⌃⇧F3 are not available; focus mode stays in the menu) or a shortcut could not be
    registered; when the config file can't be read (or is from a newer CenterFrame), a line "Settings file can't be
    read – Reset…" that opens the reset alert (below).
- **Settings window** (AppKit), built like the Settings of Apple's apps: a toolbar with one button per pane
  (*General*, *Displays*), the pane's name as the window title, fixed width, the height of the pane shown; it opens on
  the pane used last; Esc does not close it (⌘W does). *General*: **Open at Login** (SMAppService, link to Login
  Items when macOS needs approval), Screen Recording status with "Allow…" (asks macOS the first time; after that,
  also after a relaunch, the button says "Open System Settings…" and opens its pane), a short Privacy note (works only on this Mac, no network
  code, no analytics, no update check). *Displays*: every connected display left to right with name, size
  ("2560 × 1440") and an on switch; for the selected monitor: vertical position slider (0–1, "Top" and "Bottom" under
  its ends) and height slider with "Use MacBook height" (the slider is always usable: moving it unticks the box),
  shown live on the monitor; for the MacBook: "Frame on the MacBook". While the config file can't be read, a warning
  box on top of each pane says so in a plain sentence, shows where the file is and the parser's line when it gave
  one ("Unexpected character '}' around line 14, column 3."), with **Show in Finder** and **Reset Settings File…**;
  the decoder's full words are folded under "Details". Reset: after a confirmation CenterFrame starts over with its
  defaults and keeps the unreadable file beside the new one.
- **Config**: one readable, versioned JSON file in Application Support, saved 300 ms after the last change. A file
  edited by hand while the app runs is reloaded, never overwritten. An unreadable file is reported and nothing is
  saved until it is fixed or reset. A file written by a newer version is read as far as possible and never
  overwritten. Older files keep their values (a missing "MacBook on" stays off; only a brand-new config starts with
  the MacBook on). The same rules hold for `window-sets.json`, where a damaged set is dropped and the others stay.
  In debug builds `CF_CONFIG_DIR` points the app at another folder (tests). A config file that can't be read is not
  treated as a fresh install: setup is not reopened, nothing is saved, the menu and Settings show the warning.

## 2. Setup assistant

- Opens on first launch, from the menu, with `-CFShowSetup YES`, and whenever Accessibility is missing or broken at
  launch (after setup was done before: checked 5 times 1 s apart first, because right after login the answer can be
  wrong for a moment). While the Mac is locked, its displays sleep or another user's session is in front, the checks
  wait until the screen is back (apps hand out no windows then, so a working grant would look broken; 2026-11-05).
- Steps: **Welcome → Accessibility → Displays → Frame and shelves → Tabs → Smooth animations (optional) → Done**.
  The window takes each step's height (top edge kept, a short resize, the step fading in after it), so a short step
  has no empty band; page dots for where you are. One grid on every step: the step symbol (accent colour) and every
  row symbol (one size and weight, grey) stand in the same 28 pt column, the text of title and rows starts 36 pt in,
  paragraphs span the width, every sentence wraps (never hyphenated, never cut off); key caps only for real keys,
  on the right of their row; spacing 20 pt under the title and before a footnote, 12 pt between rows.
- **Accessibility**: opens Privacy & Security › Accessibility (both URL forms, MACOS.md fact 94), checks every second
  the grant **and** a live probe that really reads windows of up to 5 apps. Outcomes: works · granted but untested
  (no app with a window: allowed to continue) · **granted but broken** (outdated entry): says so and explains
  "switch CenterFrame off and on, or remove it with − and add it again"; offers Quit (CenterFrame never relaunches
  itself). The step continues by itself only after a problem was solved on it. It can't be skipped while access is
  missing; losing access later goes back to it.
- **Displays**: every connected display with its switch (the same rows as Settings › Displays). An external monitor
  that was never set up is switched on when the step shows (once per assistant session; one switched off stays off);
  the lines of every display that is on show on it while the step is open. The MacBook's row says "Tabs on the left"
  and explains its drop box (a box appears at the left edge whenever a window is moved, §11). Without a monitor the
  list ends with a grey row "No monitor connected · Connect one any time and switch it on in Settings › Displays."
  The list follows monitors plugged in or out while the step shows.
- **Frame and shelves**: a drawing (a monitor on its stand with menu bar and wallpaper, the frame in the middle as a
  softly glowing outline with a window in it, shelf windows beside it), then one row each: dragging, F3, ⇧F3,
  ⌃⌥← ⌃⌥→, ⌃⌥⌫, ⌘ while dragging (free move), Esc while dragging (no snapping).
- **Tabs**: a drawing (a MacBook screen, tabs at its left edge in the tabs' look with app glyph and title line, one
  window out beside its tab with a faint Genie trail), "Point at a tab to see its window; click it to work in it",
  ⌃⇧F3 (focus mode), the MacBook's drop box, the menu bar icon (drawn as itself); F3 works with either function-key
  setting.
- **Smooth animations**: explains the Screen Recording permission (used for the Genie funnel and the corner cover,
  §9), shows its status and one button ("Allow…", after macOS asked once "Open System Settings…"). Never blocks.
- While the assistant is open CenterFrame moves no windows (no drag handling, no hotkeys, no shelf layouts; queued
  layouts run when it closes). Bringing hidden windows back still works.

## 3. Displays and the frame

- **Profiles per monitor**, keyed by vendor + model + serial (serial 0: + display UUID + native size; two identical
  monitors: by UUID, else left-to-right position). New monitors are off until set up (the setup assistant's Displays
  step, the menu or Settings). The profile follows the monitor
  through unplugging, reboots and rearranging.
- **MacBook built-in display**: on from the start, **tabs only, on the left**, no frame and no side zones. Its frame
  is optional ("Frame on the MacBook"); then it behaves like a managed monitor.
- **Frame size**: as large **on the desk** as the MacBook screen minus its menu bar (not minus the Dock), whatever
  scaling either display uses (maintainer, 2026-12-28): the MacBook's points times the ratio of the two displays' points per
  millimetre, both measured along the long side from the size the display reports. Where a size can't be believed
  (missing, long side outside 200–2500 mm, more than 10 % off the picture's shape, or macOS' 72 dpi guess) the frame has as many points as the MacBook.
  Captured whenever the built-in display is connected, stored with its scaling, so it also works in clamshell mode
  (presets for 14" and 16" MacBook Pro until then). Optional height override, in points. Always clamped to the
  monitor's usable area (visible frame inset by 8 pt).
- **Position**: horizontally centred; vertical position adjustable (0 = top, 0.5 = middle, 1 = bottom).
- **Side zones**: the rest left and right of the frame, full usable height, 8 pt gap; a side narrower than 160 pt
  has no zone. Recomputed on every display, Dock or menu bar change.

## 4. Drag to snap (managed monitors)

- A plain click costs nothing. After 4 pt of movement with the button down, one window-server query finds the
  window. Dock, Mission Control, menu bar and system UI end the gesture. The dragged window is followed by its
  window-server bounds (AX is stale during a drag on macOS 27).
- **Move** = position changes, size stays. **Resize** = size changes and the drag started within 10 pt of the
  window's border. A title-bar drag that un-zooms a window is still a move.
- **Lines**: lines of all zones of the display under the cursor, readable on any wallpaper: a light line with a thin
  dark hairline on each side (white 60 % in a black 30 % edge; at full strength with Increase Contrast); the zone
  under the cursor (mouse only) is drawn stronger (white 95 %, 1.5 pt). Corners follow macOS window corners (16 pt).
  No landing preview, no fills. A side zone is outlined where its windows will stand (beside the tab lane, §6).
- **Drop boxes** (maintainer, 2026-12-28: tabs on the monitor as on the MacBook): while a window is moved on a monitor, the
  MacBook's "Put in Tab" box (§11: same size, look and reach) stands at the outer edge of each side zone, vertically
  centred. With the cursor in one it lights up and no zone is drawn stronger. Not in focus mode (every drop on a side is a tab
  then), nor where windows can't hide (§9).
- **Drop after a move** (60 ms after mouse-up):
  - cursor in a side zone → the window goes onto that **shelf** (§6); in a **drop box** it becomes a **tab** of that side
    at once (behind a tab, wherever its size would fit, kept through a relaunch; letting it out and back never makes it a
    shelf window again, only dragging it out of the tab does);
  - elsewhere → **dock**: the window keeps its size and place; on each axis the edge closest to a zone line within
    **20 pt** moves onto it. Nothing is shrunk or pushed inside.
- **F3 during a move** with the cursor in the frame: the window takes the frame's size on drop (a haptic tick says
  the key counted). In a side zone the
  window goes onto the shelf as usual.
- **Resize**: on release each moved edge within **60 pt** of a zone line sticks to it; while resizing, the zone whose
  line it will stick to is drawn stronger.
- **Sticky edges while dragging**: an edge within **10 pt** of a zone line holds on it until the mouse is pulled past
  (event rewriting, MACOS.md fact 41).
- **⌘** held = free: no lines, no sticking, no snapping, no size restore. **Esc** ends the gesture: nothing happens on
  release. **⌥** while moving hands the drag to macOS (CenterFrame shows and does nothing); ⌥ while resizing is
  macOS' resize-both-sides and edges still stick. At the very screen edge with macOS edge tiling on, CenterFrame steps
  aside too.
- **macOS' own tiling** (fn ⌃ F, fn ⌃ ← / →, green button) is never touched: it fills the whole screen as macOS does.

## 5. Keys

Fixed shortcuts, not rebindable. F3 combinations go through a keyboard event tap (F3 is the Mission Control key, key
code 160, 99 with standard function keys); ⌃⌥ and ⌃⌥⌘ combinations are Carbon hotkeys. CenterFrame takes F3 only
when a display with a frame exists, the front app owns the topmost normal window, that window is not full screen,
and Mission Control is not showing (decided from window-server data only); key-down and key-up are taken or passed
together. Otherwise F3 stays Mission Control.

| Keys | Action |
|---|---|
| **F3** | Window not filling a frame → **fills the frame** (of the managed monitor it is on, else the one used last, else the first; the MacBook's own frame only if it is the only one). A shelf or tab window first leaves its shelf and comes back at its earlier size, centred in the frame. Window filling the frame → **MacBook, almost maximized** (90 %, centred). Again → frame. In clamshell mode (no MacBook) the second F3 restores where the window was before; nothing remembered → 90 % of its display. F3 on a music app's mini player switches back to the big window first (§10). |
| **⇧F3** | Window → **shelf**: the one it was last on (same display), else the side with fewer windows, tie → the closer side. Back at its old place in the column if it was there before. On the MacBook alone → a left tab. |
| **⌃⇧F3** | **Focus mode** on/off (§8). |
| **⌃⌥←** / **⌃⌥→** | **Left / right half of the frame** the window is in (on a display without a frame, the MacBook alone too: of the almost-maximized area of ⌃⌥⌫, 8 pt between the halves; maintainer, 2026-11-06: macOS' own Fill already gives the whole screen). A window its app keeps wider than the half (Mail: 942 pt) stays inside that area, flush with its side (one wider than the whole area starts at its left edge). No cycling through other sizes. |
| **⌃⌥↑** / **⌃⌥↓** | **Upper / lower half** of the same area as the halves above, 8 pt between them. Only the height and the vertical place change: the window keeps its width and its place from left to right (maintainer, 2026-12-23), so ⌃⌥→ then ⌃⌥↑ gives the upper right quarter. |
| **⌃⌥⌫** | **Almost maximized**: 90 % of the usable area of the display the window is on, centred (the size F3 gives on the MacBook), on every display. Like every keyboard command it takes the window off its shelf first; the size before counts for the F10 rule (§13). |
| **⌃⌥⌘0** | Bring all windows back on screen (safety). |

Windows are never moved back onto a shelf automatically: only a drop, ⇧F3 or restoring a window set does that.

## 6. Shelf

- **Join**: a window dropped with the cursor in a side zone (or sent by ⇧F3). It is resized to the shelf's width at
  **4:3** (or its app's minimum) and stands beside the tab lane (below). **Its top stays where it was dropped**.
- **Tabs outside, windows beside them** (maintainer, 2026-12-28; before that a tab band cut each strip in the middle): on a
  monitor the outer 64 pt of a side belong to the tabs (§7), top to bottom, also while there are none. The shelf is the
  rest, one area of full height: a window stands at any height, and tabs and windows never cover each other. A shelf narrower than 160 pt
  holds no windows, only tabs. A window kept taller than the shelf by its app (read twice) is learned as that minimum and goes
  behind a tab, as does one whose minimum is wider or taller than the shelf, and those that don't fit even at their smallest heights (never the one just dropped). A
  hand resize is held to the shelf's size. In focus mode and on the MacBook alone everything is tabs; where windows can't
  hide (§9) the shelf is the whole strip.
- **Calm placement**: windows keep their places. Only when windows would overlap or run past the shelf, the others
  move aside, just enough (12 pt gap), away from the window placed last, which stays. If the column can't hold them,
  heights shrink proportionally down to 160 pt each (or the app's minimum); overlap only if even that doesn't fit.
  A window leaving the shelf does not make the others close up.
- **Hand resize** on the shelf: that size is its size there from now on, as long as its outer top corner stays in
  the strip (a window widened past the strip stays on it); otherwise it leaves.
- **Click**: the window simply becomes active. It stays on the shelf. (Clicking a back card of a stack brings it to
  the front.)
- **Stacks**: a window dragged onto a shelf window's top 44 pt band and held still (≤ 6 pt) for **0.5 s** joins it
  as a stack (an outline pulses); cards cascade **44 pt**, all the slot's size; activating a back card (click, ⌘Tab)
  brings it to the front; dragging a card out unstacks it.
- **Always inside the strip**: a shelf window never sticks out of its strip or off the screen. An app that keeps its
  window larger than asked (it is asked again once, read back twice; MACOS.md fact 102) first switches to its own
  **mini player** if it has one (§10); otherwise the window goes **behind a tab** (§7). An app settling its window
  larger than asked is never mistaken for "moved by something else".
- **Leaves** the shelf: dragged out of its strip, ⌘-dropped, any keyboard command, moved or resized by anything
  else (macOS tiling, its own app, another tool; noticed at once, it stays where that put it; its app only settling
  its size in place does not count), minimized, hidden (⌘H; a window already behind a tab stays there), closed (an
  element its app rebuilt while the window lives on is found again by its number: it stays, MACOS.md fact 16), its
  app quits, its display or zone is gone (a display missing only briefly keeps everything; one gone for good:
  §9 "Sleep, lock and displays coming and going"). **Dragging it out of the strip restores the size it had before the shelf**, under the cursor (§13).
  Moving it up or down within the strip keeps its shelf size and gives it its new top.
- Moves are eased real-window steps over 0.2 s, time-based at up to about 60 a second (an app that answers fast moves
  smoothly, a slower one gets fewer steps; one slower than 60 ms for the first step just jumps); never the window
  being dragged; one layout per strip at a time.

## 7. Tabs

- **Who has a tab**: on a monitor a window dropped into a drop box (§4) and one that doesn't fit the shelf (§6), every shelved window in focus mode, every window parked on
  the MacBook alone (§11).
- **Look and place**: 48 pt wide, 140 pt tall (every tab of a lane the same height; in a lane too short for all of them
  every tab shrinks alike, below 72 pt if need be), 6 pt gap. A rounded pill (16 pt corners, concentric with
  the icon) of Liquid Glass like the Dock's (before macOS 26 a system material with a hairline edge; opaque with
  Reduce Transparency, a clear edge with Increase Contrast), the app icon at the top (30 pt) and the text along the tab in the system label colour, 11 pt
  medium (10 pt if that fits), up to two lines across the tab: its **name**, whole; else the part that tells it
  apart (below), whole; else the icon alone (a word is never broken, nothing is cut). **Name** (maintainer, 2026-11-05:
  "the app name is enough"): the app's name. When more than one tab of a lane (group members included) comes from
  the same app, each gets a short part of its window title: the first part that is not the app's name and holds a
  letter or digit (titles split at " — ", " – ", " - ", " | ", " · ", " • ", ": "), its first words up to 12
  characters (a longer first word cut to 11 + "…"): "Safari · GitHub". Where those parts are missing or the same, the
  first such tab keeps the plain name and the others count on: "Terminal 2", "Terminal 3" (in lane order, top
  down). VoiceOver and the menus keep the full window title. Hovered: a faint highlight. **Its window out**: an accent wash and a short accent
  mark (3 × 28 pt) at the middle of the tab's inner edge, the side the window came out on. **Pinned** by a click (a window, or a group's fan): the same wash and mark in purple-pink (half system purple, half system pink, so it follows dark mode and Increase Contrast; wash 20 %, 26 % in dark mode, 30 % with Increase Contrast) instead of the accent colour. A mirror tab (below) shows its icon and text a
  little dimmed. The lane is 6 pt from the outer edge of the usable area (so a Dock on that side is never covered)
  and on a monitor no shelf window stands in it (§6): the unpinned tabs stand as one block centred in the lane, in the order
  of their windows; a pinned tab stands at its window, wherever in the lane that is, and
  the others stand around it; with no free height left the last ones go into the automatic group **More** (below,
  "Groups").
- **Tab-window size**: a window keeps **the size it had when it was put into its tab** (maintainer, 2026-12-23: "just keep
  the size from dragging it in"), never larger than the usable area beside the lane. If the user resizes it while
  it is out of its tab, it keeps that size from then on (also through focus mode, relaunch and tear-out). Only a
  window whose size is not known takes the **standard tab size**: 40 % of the MacBook screen's width (480–960 pt) at
  4:3, or its app's minimum if larger.
- **Hover** (0.18 s): the window comes out beside the lane (10 pt gap), vertically centred on its tab, inside the
  usable area at least 8 pt from its top and bottom edges (as a pinned window, so pinning it moves nothing), raised
  and its app activated, at its tab-window size. With windows pinned in that lane (below) it
  comes out only in the free gap its tab's middle lies in (moved within that gap as needed), never pushing or
  covering a pinned window; with no such gap hovering does nothing. A hovered window never stands in the way of
  another hover (only pinned ones do): pointing from a mirror tab to a tab of the same lane, or back, switches as
  between any two tabs.
- **One hovered at a time**: only one window is out on hover per display. Hovering another tab while one is out
  first lets the open one go fully back into its tab, then the new one comes out. The two never move at the same
  time. Pinned windows (below) are never touched by a hover, and nothing done with a tab on one lane or display
  closes, moves or takes the keyboard claim of a window pinned on another (maintainer, 2026-11-05: "when I have a
  tab pinned open on the MacBook I should be able to use a tab on the monitor without the one on the MacBook closing").
- **Goes back** (unless pinned, below) when the mouse is outside tab + window + 32 pt for 0.35 s; a held button, a pop-up menu of that app
  wherever it is (its menu-bar menus too), or a popover or sheet of that app under the mouse, holds it. If the user
  never clicked while it was out (into it, another window of its app, anywhere), the app that was in front before
  gets the keyboard back; going in, it goes behind every window in front of it (that app's, or the one clicked).
- **Click** on a tab: **pins** its window out (below) and gives it the keyboard; without room for it the tab
  wobbles (below) and nothing opens.
- **Pinned** (maintainer, 2026-11-05: "the window should lock out and stay out … clicking the tab again closes it"): a
  window brought out (or already out) by a click on its tab stays out whatever the mouse does and whichever window is
  clicked, until its tab is clicked again; then it goes back into its tab and the app that was in front before it
  came out gets the keyboard back (as after ⌘H), even though it was clicked. If that app was in front only through
  another window out of its tab that has gone back meanwhile, the app that window would have given it to gets it
  instead: the keyboard never goes to an app with no window in sight (Finder always has the desktop). ⇧F3, Put Window Back, tear-out, focus mode
  off, its app hidden (⌘H) and every other way off its shelf end the pin too (a drag carrying it stops there). The tab
  shows the pinned colour (§7 "Look"). A pin is not kept across a relaunch of CenterFrame or focus mode off and on,
  like a window out of its tab: the window waits behind its tab again.
- **Several pinned** (maintainer, 2026-11-05: "several tabs open at once … if there is room, otherwise it wobbles"):
  any number of windows can be pinned out of one lane while there is room. Each keeps its size; they stand one
  below the other beside the lane, 8 pt apart, never overlapping each other and never closer than 8 pt to the usable area's edges (menu bar,
  Dock); each tab stands centred on its own window (the lane's other tabs stand around those tabs as usual), so the
  tabs' order follows the windows'. A newly pinned window comes out where its tab calls it and the others move aside
  just enough, away from it (like the shelf's calm placement), smoothly as real windows. Ordinary windows do not
  count. **Not all fit** (maintainer, 2026-11-09): when the pinned windows plus the new one do not fit the usable height at
  their sizes, they all become **smaller together**: one factor for all, 8 pt gaps kept, a window that reaches its floor
  (half its own height, or its app's minimum if larger) stays there and the others shrink on; the width follows in the
  same ratio (never below the app's minimum). That size is shown only: it is never kept as the window's tab-window size
  or place, so with room again (a window put back, a bigger area) they grow back by themselves. During the drag of a
  pinned tab the sizes stay as they are. A window resized by hand while shrunk keeps the size it was given.
  **No room**: when even the floors with the gaps do not fit, a click on the tab makes it wobble (a short sideways
  shake, 0.4 s, like a refused password; Reduce Motion: none) and nothing opens. A window
  out of a mirror tab (§7 "Mirrors") is pinned only where it overlaps no window pinned in that lane (a hovered one
  goes back), and the lane's own pinned windows never cross it: dragged, they stop at it as at the edge. A pinned
  window counts at most as tall as the usable area (one sized under the Dock, or zoomed, stands inside it at that
  height). One its app makes full screen (the green button, ⌃⌘F) keeps that (D5): it leaves its shelf and its tab
  goes, like a window macOS tiles (§6). Room that shrinks (a Dock that appears,
  a smaller display) first takes the gaps, then makes the windows smaller together, then sends the oldest pinned window back behind its tab, one at a time,
  never the one pinned, dragged or placed last, never overlapping and never off screen. A drag never sends one back. Lanes and displays are independent: each lane has its own pinned windows.
- **A pinned tab carries its window** (maintainer, 2026-11-05: "the window stays the same size … then the tab should
  not go any higher, and stay there"): dragged up or down, the window comes along at its size, the
  tab centred on it, its left edge where it was. Where it meets another pinned window it pushes that one along (and
  so on) while all still fit; where it, or a window it pushes, meets the edge of the usable area the tab goes no
  further: the tab stops there together with its window, 8 pt from the edge (the window's real height counts, also when
  its app keeps it larger than asked), and stays exactly at the limit when let go, it never springs back. Sideways it
  leans and tears out as for any tab. With Screen Recording a still of each window is taken when the mouse goes down on
  the pinned tab, so the drag starts at once; it follows at the display's refresh rate while the real window waits out
  of sight in the hiding corner at its own size; on release each still glides (smooth spring) to its place, unless it is
  there already (within 1 pt), the real window is put under it once, and the still fades (0.14 s) once the window server
  shows the window there (the genie's handover). Without Screen Recording the real windows themselves follow, at most 30 times a second each.
  The lane's other tabs glide to where they stand beside the moved windows. A pinned tab's drag only carries: it
  does not reorder or group (put the window away first). Tear-out (60 pt) works as for any tab (the window is given
  back at the drop point; windows it pushed go back where they stood). A window moved or resized by hand while
  pinned keeps that left edge and size; its height in the lane is where it was put (the others move aside), and
  its tab follows it.
- **Genie funnel**: going into and coming out of a tab, a still picture of the window pours into / out of the tab
  (64 strips, 0.25 s; going in, the picture stands where the window stands among the other windows, so a window in
  front of it stays in front; going back because another tab was pointed at 0.2 s, so a switch from tab to tab is under half a
  second of motion and the two still never move at once). Needs Screen Recording, a still within 400 ms, and Reduce Motion off; otherwise the window
  simply jumps. At both ends the picture looks exactly like the window: as sharp (full resolution), its corners, its
  shadow (full at the window, gone as it narrows into the tab), exactly where and as large as the window. Coming
  out, the window already has its tab-window size in its hiding spot (§9; one waiting at another size takes it
  there first, still hidden), so its app's minimum is known and it is drawn before the picture arrives; the picture pours out to that real size, the window is placed under it while the picture still nearly covers it
  (the last quarter of the motion), and the picture fades shortly after it lands, once the app has drawn the window there (at most 0.45 s for that check).
  An app that moves its window into sight by itself while it is being sized there just comes out, without the
  picture. All pictures kept behind tabs together stay under 120 MB; over it the oldest is dropped and that window
  simply jumps out once. A picture with other proportions than the window is never stretched over it: it is taken
  again in the hiding spot, else the window jumps out without one. No snap, no jump, no visible re-layout (MACOS.md §7, facts 137–139).
- **Auto-hide like the Dock**: when an ordinary window covers the lane's tabs (≥ 24 × 40 pt overlap with the span
  from its first to its last tab) and no window of that lane is out, the tabs slide past the outer edge (or fade to
  invisible where another display lies beyond). Resting the mouse 0.15 s in the 2 pt band at the edge brings them
  back (with a Dock on that side: along the Dock's inner edge); away for 0.3 s sends them out again. A tucked lane comes out while a picture pours into it and tucks again
  1.4 s later (unless the mouse is there or one of its windows is out).
- **Away on a full-screen Space** (maintainer, 2026-11-05: tabs showed over a full-screen app but did nothing): macOS
  offers no public way to bring another app's window into a full-screen Space (MACOS.md fact 180), so on a display
  showing one (a window filling it whose app says `AXFullScreen`) the lanes tuck away as above, even with a window
  out, and the edge does not call them back. Per display; they come back as soon as that display shows a desktop.
- **Out of the way while a window moves**: as soon as any window is being moved (not resized), every lane steps aside
  the same way (slides past the edge or fades), so the drop box, a shelf or the frame is never hidden behind a tab
  (maintainer, 2026-11-05). The edge does not call them back meanwhile. On release they come back; a window dropped into
  the drop box pours into its lane as it returns.
- **Reorder**: drag a tab or a group tab up or down (a group moves as one; not a mirror). **Tear out**: drag a tab more than
  **60 pt** away from the edge (it leans 25 % before) → its window becomes a normal window at its tab-window size
  (or its app's minimum if larger), top-left at the drop point, inside the usable area.
- **Putting a window into a tab** (drop box, a too-wide drop, ⇧F3 on the MacBook): on release the window does not
  change size on screen and does not stay out: it goes straight into its new tab (Genie). A tab under the mouse at
  that moment does not open until the mouse has left it and come back.
- **From anywhere** (maintainer, 2026-11-05: "when you open an app that way its tab opens automatically"; 2026-11-06:
  "when I open the app from anywhere else and its only window is in a tab, it should open the tab,
  where normally it would just have taken the open window"): when the user brings an app to the front
  in any way (a click on its Dock item, also when it is in front already; ⌘-Tab; Spotlight; a link; Finder's "Open
  in Terminal" or a service; `open`; another app launching it) and it has a window behind a tab, no ordinary
  window in sight here and none out of its tab, the tab of its window that was out last (never out: the first in
  lane order) opens pinned (above), instead of macOS just taking the open window. After a Dock click or ⌘-Tab 0.25 s
  later (0.4 s after a click on the Dock item of the app in front), after anything else 0.6 s later, so an app that
  shows a window of its own for the request (Terminal's "New Terminal at Folder" always does) is left alone and no
  tab opens beside it. An app whose own new window appears only after its tab came out (within 1.5 s: a document, a
  large PDF; an ordinary document window, not a sheet, panel or dialog) sends the pinned window back behind its tab,
  so there are never two windows because of CenterFrame; so does the app in front before quitting or hiding within
  that time (a slow quit: macOS brought the app forward by itself after all). CenterFrame never closes a window an app opens ("we should not let it close
  windows when macOS wants to open a new one"). Never for what macOS or CenterFrame do by themselves:
  activations CenterFrame causes (a window coming out of its tab, the keyboard handed back, a window given back:
  ignored for that app for 1.5 s after they really happened); the next app macOS brings forward when the ordinary
  app in front (not a launcher or helper that hides itself when it opens something) quit or was hidden (told up to 0.5 s before the activation or any time until the decision, or that app is
  gone or hidden at the decision: macOS often tells it late), or within 0.5 s after ⌘W, ⌘M, ⌘Q, ⌘H or a click on a
  window (its close or minimize button, counted from mouse-up) when the app in front before shows no window here
  any more, or after one of CenterFrame's own windows closed; Finder within 0.5 s after a click on the wallpaper (no
  window there, not the Dock); the app macOS activates within 1 s after a desktop change or with one between the
  activation and the decision (only the MacBook alone: a change after the activation counts when none of the app's
  tabbed windows was on the desktop the user left, macOS going to them); anything while Mission Control shows. A click on that very app's Dock item within 3 s
  before (a slow launch never falls onto another app; folders, stacks, the Trash, minimized windows and documents
  in the Dock never) or ⌘ let go after ⌘-Tab within 1 s before always counts, except after an app quit or hid
  (⌘-Tab) and for CenterFrame's own activations and Mission Control. ⌘-Tab, ⌘W and ⌘M are seen only while the key
  tap runs. With the MacBook alone and the window on another desktop: there is no public way to switch desktops
  (D5, D6), but macOS itself switches to a desktop with the app's windows when it activates the app if "When
  switching to an application, switch to a Space with open windows for the application" is on (CenterFrame only
  reads it, for its log); the tab then opens there once the desktop change is told (within 3 s), for every way of
  opening the app. With the setting off the app comes to the front and its tab waits on its own desktop. Every
  decision for an app that could open a tab is in the log (`open:` and `dock:` lines); an app that shows a window
  already is not logged at notice level.
- **Right-click**: **New Group With** ▸ and **Add to Group** ▸ (below, "Groups"), **Desktops** ▸ All Desktops (default) / This Desktop
  Only / Not on This Desktop, **Put Window Back** (the window becomes a normal window where it would come out of that
  tab: beside it, on the tab's own display, inside its usable area). A desktop choice that would leave the tab on no
  desktop at all is refused.
- **VoiceOver**: a tab is a button named "<app>: <window title>"; press = click; action Put Window Back; VO-Shift-M
  opens its menu. A group tab is a button "<name>, group of N windows"; press pins its fan open or closes it (like a click); actions Open, Rename and
  Ungroup (a group the user made). A member in an open fan is a button like a tab, with Remove from Group as well. "<App> moved to a tab" is announced when a window goes behind a new tab. The
  choices live in memory: after a restart, or when the tabs switch between "every desktop" and "own desktop" (a
  display came or went for good, §9), every tab is on all desktops again.

### Groups

Several tabs of one lane as one tab, like Safari's tab groups (maintainer, 2026-11-05: "one tab, quite normal, named by
topic, without the app icons, but sharing the apps' colours with gradients"). A group is one the user made, an
automatic **app group**, or the automatic **More** of a lane without free height for all its tabs.

- **App groups** (maintainer, 2026-11-09): when a lane is crowded (its tabs would not all fit at their minimum heights, 72 pt
  a tab, 56 pt a group), the tabs of one app become one group named after the app, before anything goes into More: first
  among the foreign tabs (mirrors, carried tabs), then among the rest; each step takes the app with the most single tabs
  (two at least; a tab in a user group or pinned never) and measures again. They are worked out at every layout and never
  saved. The fan opens and shows the members like a user group's; no rename, no ungroup. A tab dragged out of the open
  fan into the lane stays a tab of its own while CenterFrame runs (it is not grouped by app again). Still crowded after
  that: More, as before. A lane with room is untouched; the MacBook alone groups the same way, mirrors first.

- **Making one**: drag a tab onto another tab of its lane and hold it still (≤ 6 pt) over the target's middle (its
  height without the top and bottom 25 %) for **0.5 s**, like folders on the iPhone: the target is armed (accent ring
  and wash, a haptic tick) and the lane keeps its order meanwhile (near a tab's edges the drag reorders as before).
  Let go while armed: the two make a group (the target first), or the tab joins the target's group at its end.
  Right-click a tab: **New Group With** ▸ <a tab of the lane>, **Add to Group** ▸ <group name>. Not for mirrors,
  never into More.
- **Look**: one tab, the same width, glass and 16 pt corners as a tab, as tall as its tallest member's
  tab would be (72–140 pt; a crowded lane squeezes it down to 56 pt). No icons: its name runs along the tab like a
  title (11 pt medium, 10 pt if that fits, else cut with "…"). Its background carries the members' colours as a
  smooth vertical gradient in member order (first member on top, stops evenly spaced: two apps top → bottom), over the
  material at 30 % (36 % in dark mode; 20 % on the opaque backing of Increase Contrast; Reduce Transparency makes the
  material opaque as for tabs), so the label colour stays readable. An app's colour is the dominant colour of its
  icon, worked out locally from a 32 × 32 copy (transparent, near-white, near-black and grey pixels ignored; of 24
  hues the one with the most saturation summed over its pixels wins, its pixels' average is the colour), kept per
  app; a grey icon gives the system grey.
- **Name**: suggested from the members and following them: windows of one app → the app's name; apps sharing an App
  Store category (`LSApplicationCategoryType`, read from the app's own Info.plist) → its plain name ("Music",
  "Productivity", "Social Networking", "Developer Tools"; every kind of game "Games"); otherwise "Mail & Calendar",
  "Mail, Calendar & 1 More". **Rename**: double-click the group tab, or Rename Group…: a field appears right beside
  the tab with the name selected; Return, a click elsewhere, another desktop, a tab or a fan used keeps what was typed
  (like Finder), Esc keeps the old one; the app in front before keeps the keyboard; at most 40 characters;
  an empty name goes back to the suggestion. More is always "More".
- **The fan**: hovering the group tab (0.18 s, like a tab) opens it: the member tabs slide out of the group
  tab **upward**, each a normal tab (icon and title, its own tab height), 6 pt apart, the first member on top, the one
  next to the group tab first, 25 ms apart, on the soft spring (response 0.35 s, damping 0.8); **downward** when the
  usable height above can't hold them; when neither side can, on the roomier side with every member shrunk alike
  (down to 56 pt). Reduce Motion: they fade in (0.15 s). One fan is open at a time per display; displays never
  touch each other's fans (maintainer, 2026-11-05, as for pinned windows). It closes (back into the group
  tab, 0.2 s; Reduce Motion: a fade) **0.3 s** after the mouse left group tab and fan (+8 pt), never while a member's
  window is out. A lane with an open fan never tucks; a window move or a desktop change closes it. All members stand
  in one panel and move by Core Animation inside it (MACOS.md fact 142).
- **Pinned open**: a click on the group tab opens its fan and keeps it open when the mouse leaves, until the group tab
  is clicked again (or a window move, a desktop change, the lane tucking, another group tab on that display clicked).
  The group tab shows the pinned colour (§7 "Look"). While a fan is pinned, hovering another group tab on that
  display does not open its fan (a group tab on another display opens as usual);
  the lane's other tabs still open and pin as usual (maintainer, 2026-11-05), those still in sight: a tab that stepped
  past the edge to make room for the fan cannot be used until the fan closes.
- **Room for the fan**: while a fan is open, the lane's other tabs it would cover (or come closer to than 6 pt) slide
  out of its way on the soft spring, keeping the 6 pt gap and pushing the next one on (above the group tab upward,
  below it downward); a tab that would be pushed past the usable area slides past the edge instead (fades where
  another display lies beyond). They slide back when it closes. A pinned window's tab never moves for a fan: it
  stays on its window, and the other tabs make room around it (past it if need be). A tab past the edge counts as
  reachable like a tucked one (D7: the fan closes on a click, or by itself when it was opened by hover). (maintainer, 2026-11-05: the fan "must not just
  cover the other tabs".)
- **Belonging together**: while open, group tab and members are held by one faint outline 3 pt around them (16 pt
  corners, a 0.75 pt hairline in the label colour at 14 % and a 3.5 % fill; 45 % and 1 pt with Increase Contrast, no
  fill), growing out of the group tab with the members and shrinking back with them.
- **Members** work like tabs: hovering one brings its window out exactly like hovering a tab (beside the lane, 10 pt,
  centred on that member; only in a gap between pinned windows; one hovered window per display; the picture pours
  into and out of the member), a click pins its window out among the lane's pinned windows (the fan stays open while
  it is out; its tab stays in the fan, so it is not carried and may stand a little off its window when others push
  it), or wobbles without room, VoiceOver presses it. A member is not carried by dragging: a drag
  lifts it out of the fan (below). Right-click a member: Remove from Group, Desktops ▸, Put Window Back.
- **Leaving**: a member dragged out of the fan and let go in the lane is a tab of its own again, standing where it
  was let go; pulled more than 60 pt away from the edge it tears out like a tab; let go inside the fan it goes back.
  A group left with one member dissolves. Right-click the group tab: its members (pick one to bring it out),
  **Rename Group…**, **Ungroup** (every member a tab of its own again, where the group stood). More has no rename or
  ungroup and keeps no member that is dragged out (its members only come out or tear out); it follows the lane's room
  (with room again, its tabs stand on their own; a group the user made that ends up in More shows its members there).
- **Moving**: a group tab dragged up or down moves as one; it never tears out (it only leans).
- **Desktops**: a group tab follows exactly the rule of its members' tabs, so group tab and tabs always come and go
  together (maintainer, 2026-11-05: group tabs came back half a second after the other tabs). Chosen per window as for
  tabs (a member's menu). With more than one display it is on every desktop and shows where any member shows, its
  fan holding those members, ordered in and out at the same moment as the other tabs. With the MacBook alone it
  stands once on every desktop its members' tabs would stand on (a member's window's desktop; a member whose
  desktop is not known: where its group tab was first shown, else the desktop the user is on) and slides with that
  desktop when macOS switches desktops, like a window's tab; its fan there holds that desktop's members. A hidden
  window never leaves its own desktop there.
- **Lasts**: the user's groups are kept in their own file, `tab-groups.json` (the boot time, and per group its name
  and its member window numbers in order). They survive a relaunch of CenterFrame in the same boot, never a restart of
  the Mac; windows the window server no longer knows are dropped on load. After every pass over the record and every
  carry back, a member on another shelf than its group leaves, and a member on no shelf leaves only once nothing waits
  for it (no record owed a way back, and its window gone): one waiting on another desktop, or while Accessibility does
  not answer yet, keeps its group. A carried tab (§9, §11) keeps its group; with focus mode off and on again, members back
  behind tabs form their group again.
- **Hard rule** (D7): a member is reachable only through its group tab: the group tab is ordered in on this desktop
  and overlaps a display or is tucked, and the member is in its fan here (or the user's desktop choice shows it
  elsewhere); with the MacBook alone, as for a window's tab, through its group tab on the desktop it stands on.
  Otherwise the watchdog brings its window back.

### Tabs and desktops

- **More than one display connected**: tabs are on **every desktop**. Using a tab whose window lives on another
  desktop first brings the window over (an out-of-sight hop through another display's corner, MACOS.md fact 53);
  if that fails, hovering does nothing and a click activates the app, so macOS switches to the window's desktop.
- **MacBook alone** (2026-12-23): tabs are on **every desktop** too (tucked away over a full-screen app, as above: macOS lets no ordinary window in there). Using a tab whose
  window is elsewhere brings its **app** to the desktop the user is on (a private call, D6; MACOS.md fact 183). That
  moves all windows of the app, so it is done only when no other window of it shows on another desktop
  and the user has not assigned the app to a desktop in the Dock; otherwise hovering does nothing and a click goes to
  the window's desktop.
- **MacBook alone, desktops cannot be read** (the call's fallback): a tab shows only on its window's own desktop. The
  right-click desktop choices are disabled there. Which desktop
  a hidden window is on is never read from "not on screen" (a parked window can say so on its own desktop,
  MACOS.md fact 131): it is the desktop it was last seen on together with its tab. When that is not known (after a
  relaunch, or when the tabs were made again for a display that went), its tab is made on the desktop the user is
  on; a click on it then brings the window's desktop (as below). A window known to be on another desktop gets its
  tab there when the user comes to that desktop.
- **The mode** ("every desktop" or "own desktop") changes only once things are calm and a display came or went
  for good (§9), never for a display that blinks off on wake.
- **Mirrors**: with more than one managed display, every managed display's left lane also shows the tabs of the other
  displays' hidden windows; using a mirror brings the window out on that display. They stand in the lane like the native tabs.

## 8. Focus mode (⌃⇧F3)

Every shelved window on every managed display goes behind a tab (with the Genie funnel), tabs in column order.
Hover, click and auto-hide as in §7. ⌃⇧F3 again: all windows come back to their shelf places. Stays on across
relaunches; while it is on, its switch in the menu is lit and the menu bar icon its focus-mode variant (§1). Stacks
don't shuffle while it is on. While no managed display has a shelf (the MacBook alone) and focus mode is off,
⌃⇧F3 does nothing and stays macOS' key, and the menu item is disabled. ⌃⇧F3 goes through the key tap only, like
F3: a Carbon hotkey would take the key even then, so without the tap focus mode is in the menu only (§1).

## 9. Hiding and safety: no window is ever lost

- **Hiding spot**: a window behind a tab waits in the display's bottom-right corner at the size it comes out at (its
  tab-window size, asked no larger than its display), only moved there, never shrunk (maintainer, 2026-11-06: "better if
  they are kept at the size they are, otherwise it looks laggy in Mission Control"; apps also
  open new windows at the size their last one had). macOS keeps a 1 pt column, lifted 107–127 pt. The record keeps
  its size too, and every way back asks for it. With Screen Recording a click-through **corner cover** shows the
  wallpaper over that 1 pt column. Hiding needs free space beyond the outer edge and below-right of the display, as
  far as the display is large; where that isn't free, windows stay on screen. A window found waiting there at
  another size (shrunk by a build before 2026-11-06, its tab-window size changed, larger than its display) is given
  its size once, out of sight, at its next layout; an app that keeps it otherwise is not asked again for that size.
  A window waits there at most as large as its display; one its app keeps larger stays so (asked once).
- **Order**: the tab is on screen before its window goes out of sight; the record is written before anything goes out
  of sight.
- **Record** (`shelf-stash.json`): every shelved window (visible or hidden): window number, app, card size, display,
  side, top. Read at launch: hidden windows that still exist come back to their shelf, visible ones rejoin it. Only in
  the same boot session (window numbers restart after a reboot): after a new boot (`kern.boottime` changed) the record
  is dropped. Retried for 60 s while Accessibility isn't ready.
- **Record, relaunch**: the record also keeps each tab's place in its lane's order, the tab-window size, the app
  minimum learned on that shelf (a window too wide for the column goes straight behind its tab again) and, for a
  carried tab (below), the shelf it came from. A relaunch in the same boot puts every tab back (a tab of a MacBook
  that is not switched on takes the MacBook in again, §11); its windows come back on screen while CenterFrame is
  away (quit, above) and go behind their tabs again on launch. The record keeps where each one really landed (place
  and size: staggered, maybe larger than asked by its app); it goes behind its tab again only while it stands exactly
  there (±4 pt), so a window the user moved or resized meanwhile stays an ordinary window; at its first layout it is
  judged by its own frame (Accessibility), never by the window server's view (MACOS.md facts 131, 166), so a member
  of a tab group goes behind its group tab like any tab and the group keeps its name and order. A window in sight on
  another desktop (or minimized, or its app hidden) waits until the user can see it: nothing moves it to this
  desktop and nothing hides it meanwhile; it is tried again on every desktop change (twice, a second apart, with no
  back-off between them) and by the 5 s backstop. Quitting first brings every window back (hidden and owed) and
  only then reads where they landed (window server, no Accessibility call), so reading never costs a return. Every
  decision of the relaunch is logged, one line per window (rejoins / forgotten and why / waits and why). Desktop
  choices are memory only; tab groups have their own file (§7 "Groups").
  After a restart of the Mac nothing is rejoined (maintainer 2026-11-04: not persistent after a restart unless a window
  set is restored, §12); windows in hiding spots come back through the stray rescue.
- **Watchdog**: a hidden window whose tab is not reachable for 1.5 s comes back on screen (checked on every relevant
  event, a 2.5 s re-check and a 5 s backstop while anything is hidden or owed a way back). A tab counts as reachable
  by its **state**, not its position: ordered in on the active desktop and overlapping a display, or tucked away by
  auto-hide. On the MacBook alone, a window on another desktop counts as reachable through the tab standing on that
  desktop (or made there when the user comes to it, §7). Tabs also exist on full-screen Spaces (tucked there, §7
  "Away on a full-screen Space", so they count as reachable); the watchdog skips a full-screen Space without tab panels. It releases nothing while things are under way
  (below) nor for the windows of a briefly missing display. While only displays change its clocks pause and go on
  from there once calm, so they add up across the calm moments of a cable that keeps blinking; after sleep, display
  sleep, the lock screen or another session they start over.
- **Sleep, lock and displays coming and going** (device log 2026-11-04: a monitor blinking off for 2.3 s on wake
  cost four tabs): sleep, display sleep, the lock screen, another user's session and display changes are "under
  way" until macOS says they are over, and a settle time after (5 s after wake, display wake, unlock or coming back;
  3 s after the last display change, at most 20 s for a display that keeps flickering: changes less than 10 s apart
  count as one burst, so a cable that blinks every few seconds is calm for good after 20 s). Meanwhile nothing is given
  up: tabs, shelves and focus mode stay exactly as they were, the tab mode does not switch, the watchdog does not
  release, a window macOS moves is not "moved by something else", the MacBook's shelf is not ended for a monitor
  that stands beside it for a moment, and no stray rescue runs. Displays that are there are laid out as usual.
  Then everything is checked again on the state as it is: tab mode, every shelf, the stray rescue, the watchdog.
  - A display **missing briefly** (back within 5 s of calm time) keeps everything: its hidden windows stay hidden
    with their tabs; visible shelf windows that macOS moved meanwhile go back to their places.
  - A display **gone for good** (missing 5 s of calm time; maintainer, 2026-11-09): the tabs **made on an external monitor lose their tab
    state**: their windows come back on screen as ordinary windows (staggered, D7, released together: ledger, record,
    groups cleaned up). Tabs carried there earlier from another display **stay tabs**: they move to the
    MacBook's left lane (else the left lane of the leftmost other managed display that can hide windows; with the
    lid closed the MacBook is the one gone) and wait in that display's hiding spot at their tab-window size,
    behind a tab whatever that shelf's column would do. When their display is back (and calm) they go back to the
    shelf they came from, at their places there (behind a tab again if that shelf puts them there: too wide, focus
    mode). Its visible shelf windows were moved onto a remaining display by macOS: they leave their shelf there and
    are ordinary windows (not carried). Where no display can hide the tabs, their windows come back on screen
    (staggered, D7). A window carried is put on another shelf by the user: it belongs there.
  - **Quit while a display is missing briefly**: its windows behind tabs are carried first (as for a display gone
    for good) and come back on screen on their host; the record keeps them as carried tabs at the place they came
    back to, so a relaunch puts them behind their tab there and they go home once their display is back.
- **Stray rescue**: at launch, once things are calm after sleep, lock or display changes, and 2 s / 6 s after any
  app launch (not while things are under way), a window lying in a hiding
  spot that CenterFrame does not hold comes back centred on the main display (at least 720 × 520 if it was shrunk,
  through the screen guard). Other apps' own off-screen windows are left alone.
- **Quit** (also SIGTERM, SIGINT, SIGHUP; at most 3 s in all: the worker's pass, then one last pass on the main
  thread that starts no Accessibility call that could end past the 3 s; the key taps stop first), **logout / restart
  / shutdown** (`willPowerOff`; shelves resume after 90 s if the Mac stays on), switching a display off, losing its
  zone, a gone display's tabs that no display can take (above): every hidden window comes back on screen first
  (staggered one title bar apart).
- **Screen guard**: every placement meant to be seen is checked against the real screens; a window that would land
  where no screen is goes to the nearest screen.
- A window whose Accessibility element is destroyed while it lives on is found again and brought back, never forgotten
  off screen.

## 10. Mini players

When a music app's window joins a shelf or a tab, CenterFrame presses the app's **own** "switch to mini player" menu
item (exact English or German title; MACOS.md fact 108); after 600 ms the app's mini player window (another window
of it, at most 700 × 700 pt) takes the place (on the MacBook alone: a real window just right of the tab lane, no
tab). **F3** on the mini player switches back and puts the big window into the frame. The big window leaving the
shelf otherwise closes the mini player. Only what CenterFrame switched is switched back. An app without such an item
is treated like any window. Today: Apple Music. Spotify 1.3 offers no reachable item (MACOS.md fact 109), so it is
an ordinary shelf or tab window (its menu is still searched, so a version that offers the item works). CenterFrame
never draws its own player.

## 11. MacBook alone

- No frame, no lines, no sticky edges: a drag on the MacBook is free.
- **Drop box**: whenever a window is moved on the MacBook (tabs only, or not switched on, and hiding possible),
  wherever the cursor is, a rounded box (64 × 160 pt, 20 pt corners, the tabs' glass, a sidebar
  symbol and the caption "Put in Tab") fades in 8 pt from the left edge of the usable area (beside a Dock on the
  left, never over it), vertically centred; with the cursor in it (+12 pt, and against the very edge) it fills with
  the accent colour and grows 10 % (a haptic tick when it fills). Its colours follow light and dark mode and the
  accent colour; VoiceOver knows it as "Put in Tab". Release there → the window goes straight into a left tab (§7 "Putting a window into a tab"). Released against the very edge with
  macOS edge tiling on, it waits 450 ms before parking so macOS doesn't tile it. The box fades out when the drag
  ends or Esc, ⌘ or ⌥ is pressed. (maintainer, 2026-11-05: it must come with every window move on the MacBook, not only near
  the edge.)
- A MacBook that is not switched on is taken in (in memory) while it holds a tab.
- Where the space beyond the MacBook's left edge or below-right of it is taken by another display (§9), windows
  can't hide there: no drop box, and the MacBook's tab windows come back on screen (staggered) and leave that shelf
  (decided only once things are calm: a monitor reconnecting can stand there for a moment).
- **A monitor unplugged** (gone for good, §9): the tabs made on it (an external monitor; the MacBook's own tabs are carried as before) come back as ordinary windows on the MacBook
  (they do not return to the monitor's shelves when it is plugged in again); tabs carried there earlier from another
  display stay tabs. Its visible shelf windows stay ordinary windows on the MacBook.

## 12. Window sets

- Menu **Window Sets** ▸ **Save Current Arrangement…** (name, up to 40 characters; up to 12 sets; same name replaces),
  one item per set to restore (the one restored last has a checkmark), **Delete** ▸.
- **Stored** (`window-sets.json`): per window of a regular app: bundle id, title, frame, and if on a shelf or behind
  a tab: display, side and top. Windows behind tabs are taken from CenterFrame's own record, not from the screen.
  Never window contents.
- **Restore**: per app, same title first, then the n-th remaining window. Shelf entries go back onto their shelf at
  their saved top (if that display is connected and managed), others to their frame (inside the main display if
  theirs is gone). **Apps that are not running are opened** (macOS `openApplication`, without activating) and their
  windows used as they appear (up to 10 s); an app only reopens the windows it restores itself.

## 13. Size restore (F10 rule)

A window CenterFrame resized (F3, halves, ⌃⌥⌫, shelf, zone fill, docking that resized it) gets the size it had before
back the moment the user starts dragging it away, under the cursor (top edge kept, cursor keeps its place along the
title bar). Several placements in a row keep the size from before the first one (F3, then ⌃⌥←, then dragging out
gives back the original size). Only while it is still where CenterFrame left it (±3 pt); a window the user resized
since keeps its size; ⌘ = no restore. At most 64 windows remembered, memory only.

---

## Non-functional requirements

| | |
|---|---|
| Permissions | Accessibility is required. Screen Recording is optional (stills for the Genie funnel and the corner cover only). Input Monitoring is never needed: the key tap takes only F3 combinations. It also notices ⌘-Tab, ⌘W, ⌘M, ⌘Q and ⌘H (which app comes forward next, for the tabs), passes them and every other key on unchanged, and records nothing. |
| Local only | No network code, no telemetry, no update check (updates are manual), no third-party dependencies. Checked by `scripts/check-no-network.sh`. The only process-level action allowed is opening an app through `NSWorkspace` for window sets. The only URL scheme opened is `x-apple.systempreferences:`; "Show in Finder" only selects a file. |
| Public API | Public API only, with two documented exceptions: `_AXUIElementGetWindow` (window number of an AX element), with a frame-match fallback, and the five desktop calls in `AppDesktop.swift` (MacBook alone, §7), with a click that goes to the window's desktop as fallback. See DECISIONS.md. |
| Never weaken macOS | No SIP, Gatekeeper or TCC changes, no writing other apps' or system defaults, no killing system processes, no Mission Control or Spaces setting changes. |
| Performance | Event-driven, ~0 % CPU when idle. Every AX call has a timeout (0.25 s) and runs off the main thread on one worker, one at a time, so a hung app never freezes CenterFrame. Two exceptions: the access probe of Setup and launch (reads only, beside the worker, so a busy worker can't make access look broken; 0.2 s per call, up to 5 apps) and the capped last pass while quitting (§9). |
| Robustness | Full-screen, minimized and immovable windows are skipped silently. |
| Testability | Geometry and rules live in `CenterFrameCore`: pure Swift, no AppKit, own `ScreenRect`/`ScreenPoint`/`ScreenSize`, tested with Swift Testing, builds on Linux. One coordinate conversion (Core `Coordinates.flipped`, its own inverse). |
| Build | Swift package, Command Line Tools only (no Xcode): no SwiftUI (its property wrappers need Xcode's macro plug-in on the macOS 27 SDK). Stable self-signed identity so the Accessibility grant survives rebuilds. macOS 14+, tested on macOS 27. The CLT build the Mac's own architecture; a universal binary needs Xcode's build system. |

## Later (not in this version)

Custom layouts and dead areas (together), widgets for windows without a mini player (would need a change to D4),
Twin layout for ultrawide monitors. 
