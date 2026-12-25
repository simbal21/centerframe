# CenterFrame decisions

The rules behind the code. Each entry says what was decided and why.

## D1 Native Swift package, AppKit only, no Xcode

- One Swift package, two modules: `CenterFrameCore` (pure logic, own geometry types, no AppKit or CoreGraphics,
  builds and tests on Linux) and `CenterFrameApp` (the macOS layer, only declared on macOS).
- All UI is **AppKit**. No SwiftUI: on the macOS 27 SDK even `@State` is a macro whose plug-in ships only with
  Xcode, so a SwiftUI app cannot be built with the Command Line Tools alone.
- `scripts/build-app.sh` turns the executable into a signed `.app`. A stable self-signed identity keeps the
  Accessibility grant across rebuilds (macOS ties the grant to the signature).

## D2 Local only

A window tool needs Accessibility, which can read and control every app. Nobody should have to trust that it
sends nothing anywhere.

- No networking of any kind: no telemetry, crash reports, update checks or web links. No third-party dependencies.
  No dynamic code loading, no AppleScript, no Apple Events.
- **One process-level action is allowed**: opening an app through `NSWorkspace.openApplication` when a window set is
  restored and that app is not running (maintainer, 2026-11-04). CenterFrame never launches anything else, never runs
  commands and never relaunches itself.
- The only URLs opened are `x-apple.systempreferences:` links into System Settings.
- "Show in Finder" (the unreadable settings file in Settings, the app itself in the setup assistant's stuck-access
  help) selects that file in a Finder window (`NSWorkspace.activateFileViewerSelecting`); it opens nothing.
- `scripts/check-no-network.sh` enforces this; it runs before every commit and in CI. It guards against accidents; review covers the rest.

## D3 Screen Recording is optional and only for stills

With the optional Screen Recording permission CenterFrame takes **ScreenCaptureKit stills of single windows** for the
Genie funnel into and out of a tab, and one still of the wallpaper slice for the corner cover. When a window comes back,
a few tiny stills (under half a second) are compared to see whether the app has finished drawing it. Stills live in memory
only, as long as the animation runs or the window waits behind its tab (all kept ones together at most 120 MB; over it
the oldest is dropped). Never written to disk, logged or
sent. No streams, no audio, no whole-screen capture. Without the permission everything works; windows then jump.

## D4 Real windows only

CenterFrame moves and resizes the apps' own windows (Accessibility). It never draws its own imitation of another
app's window: no live mini windows, no home-made players or widgets. Where an app has its own compact view (a mini
player), CenterFrame switches to it through the app's own menu item. Pictures appear only for the moment of an
animation (D3).

## D5 Work with macOS, never against it

- macOS' own tiling (fn ⌃ F, fn ⌃ arrows, edge tiling, the green button) keeps its own result. ⌥ while moving hands
  the drag to macOS. CenterFrame's free key is ⌘.
- F3 is taken from Mission Control only when CenterFrame can act; otherwise the key stays macOS'.
- Never weaken the system: no SIP, Gatekeeper or TCC changes, no writing other apps' or system defaults, no killing
  Dock, WindowServer or SystemUIServer, no Mission Control or Spaces setting changes. A feature that would need any of
  that is dropped.

## D6 Public API, with two exceptions

Public API only. The first exception is `_AXUIElementGetWindow`, which gives the window number of an Accessibility
element. Without it two windows with the same frame cannot be told apart and a dragged window (whose AX position is
stale) cannot be matched. It is read-only, used by most window managers for years, and has a fallback: match by frame
(sum of edge distances ≤ 8 pt). Any further private call needs its own entry here, with a public fallback.

The second (2026-12-23, the maintainer asked again for tabs from every desktop on the MacBook alone): `CGSMainConnectionID`,
`CGSCopyManagedDisplaySpaces`, `CGSCopySpacesForWindows`, `CGSCopyWindowsWithOptionsAndTags` and `CGSProcessAssignToSpace`, all in `AppDesktop.swift`. The
last is what the Dock's "Assign To" uses. It works with SIP on, and the assignment is released at once, so no setting
stays behind. An app is moved only with one display; with several, the calls only read which desktops show and where a
pinned window is. Fallback: a click activates the app and macOS goes to its desktop. Risk taken: a
macOS update may change or remove these calls; they are linked, so a removed one would keep the app from starting until
it is rebuilt without them.

## D7 No window is ever lost

Hiding a window behind a tab is only allowed while its tab is reachable. Order: tab on screen first, record written
first, then the window goes out of sight. A watchdog, a record that survives a relaunch (same boot only), stray-window
rescue, and bringing everything back on quit, logout, unplugging and loss of a zone make sure every window can always
be reached. When in doubt a window comes back on screen.

Not on a moment that is about to change again (2026-11-04, maintainer: "after sleep (and in general) the
tabs should stay … and when the monitor goes away the tabs remain"): while sleep, lock, another session
or a display change is under way, and a few seconds after, the watchdog waits and nothing is given up; then
everything is checked again. A display gone for good: tabs made on an external monitor come back as normal windows; MacBook tabs and tabs carried in from elsewhere are carried as before (to the MacBook's left lane); only
where no display can hide them do their windows come back on screen. Tabs survive a relaunch in the same boot,
never a restart of the Mac ("after a restart … it should not persist, unless you then activate a
window set").

## D8 Hiding spot: bottom-right corner, at the window's real size

macOS refuses to move a window fully off every display. Measured on 2026-10-28: in the bottom-right corner it keeps a
1 pt column, lifted 107 pt (Finder 127 pt); pushed sideways it keeps about 40 pt. So a hidden window waits in the
bottom-right corner at the size it comes out at, only moved there. Until 2026-11-06 it was shrunk to 1 × 1 (its app's
minimum) for a shorter column; the maintainer chose real size ("better if they are kept at the size they
are"): apps remembered the tiny frame for new windows, and Mission Control showed the windows tiny. Hiding needs
free space beyond the strip's outer edge and below-right of the display, for a window as large as the display.

## D9 Tabs on every desktop, where macOS allows it

With a second display, tab panels join all desktops and a window on another desktop is brought over by an out-of-sight
hop through another display's corner (an Accessibility move puts a window on the active desktop of the display it
lands on). With the MacBook alone there is no display to hop through; since 2026-12-23 the window's whole app is
brought over instead (D6, fact 183), only when no other window of it would be dragged along. Where that is not
possible, hovering does nothing and a click goes to the window's desktop. A group tab always follows the same
rule as its members' tabs, so group tab and
tabs come and go together (2026-11-05).

## D10 Fixed shortcuts, small surface

The shortcuts are fixed (F3, ⇧F3, ⌃⇧F3, ⌃⌥← / ⌃⌥→, ⌃⌥↑ / ⌃⌥↓, ⌃⌥⌫, ⌃⌥⌘0). Fewer settings, less code to audit. English only.
Features are added only when the maintainer wants them; every addition must fit the idea in SPEC "The idea".
