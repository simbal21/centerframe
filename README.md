<img src="docs/media/icon.png" width="96" alt="CenterFrame icon">

# CenterFrame

**Big monitor. Laptop focus.**

CenterFrame puts a frame exactly the size of your MacBook's screen in the middle of your external monitor. The size is measured in millimetres, so it stays the same whatever scaling you pick. You work there at the size you are used to. Everything else goes aside: onto a shelf next to the frame, or behind a tab at the screen edge.

Without a monitor, the tabs work on the MacBook alone.

Free. Open source. No network code.

<img src="docs/media/demo.svg" width="100%" alt="Animated drawing: a window fills the frame in the middle of the monitor, moves to a shelf, another takes its place, and a third comes out from behind a tab at the screen edge.">

<sub>A drawing, not a screen recording.</sub>

## What it does

| | |
|---|---|
| **Frame** | A MacBook-sized area in the middle of the monitor. **F3** fills it with the front window. |
| **F3 again** | Sends that window to the MacBook, and back. |
| **Shelves** | Park windows beside the frame. They stay real, visible windows, only smaller. |
| **Tabs** | Drop a window on the box at the screen edge and it waits behind a tab. Point at the tab to bring it back, click to keep it out. |

## Why not Stage Manager or a tiling tool?

Stage Manager also keeps one thing in the middle, but that middle has no fixed size. Tiling tools divide the whole screen, and on a big monitor that makes every window larger than you need. CenterFrame keeps the middle at one size you already know and uses the rest of the monitor as storage.

If you like tiling, keep your tiling tool. CenterFrame leaves macOS' own tiling alone.

## Install

The app needs macOS 14 or later (so far only run on macOS 27, see [Works with](#works-with)). Building it needs a macOS that can run the Command Line Tools 26; on an older one take the download.

**Build it yourself.** Needs the Xcode Command Line Tools 26 or later (`xcode-select --install`), not Xcode. Clone into a folder whose path has no colon.

```sh
git clone https://github.com/simbal21/centerframe && cd centerframe
./scripts/build-app.sh
cp -R build/CenterFrame.app /Applications/
open /Applications/CenterFrame.app
```

A build signed ad hoc loses its Accessibility permission every time you rebuild it. To keep it, run `./scripts/create-signing-identity.sh` once before building: it makes a self-signed certificate in your login keychain and trusts it for code signing, for your user only (macOS asks for your password). Any program that can use that key could sign itself as CenterFrame, so skip this if you don't rebuild often. To undo it, delete "CenterFrame Local Signing" in Keychain Access.

**Or download** the app from [Releases](../../releases/latest). It is not notarized, because I have not paid for an Apple developer account, so macOS refuses it the first time:

1. Move CenterFrame to Applications and open it once. macOS blocks it.
2. Within an hour: System Settings › Privacy & Security › scroll down › **Open Anyway**, then confirm with your password.

On first launch a short assistant asks for the Accessibility permission. CenterFrame needs it to move other apps' windows. Screen Recording is optional and only makes the animations smoother.

## Privacy

An app with the Accessibility permission can read and control every other app. So:

- No network code, no telemetry, no update check, no third-party code. `scripts/check-no-network.sh` searches the source for all of these and runs in CI.
- Screen Recording, if you allow it, is used for still pictures of single windows (and a slice of wallpaper) for the animations. They are kept in memory while a window waits behind its tab, never written to disk.
- On disk, in `~/Library/Application Support/CenterFrame`, as readable files: your settings, which windows are on shelves and behind tabs (so none is lost), your tab groups, and window sets if you save any. Window sets contain window titles, the settings contain the serial numbers of your displays: look before you paste them into an issue.
- The macOS system log on your Mac gets short notes about what CenterFrame did, with app names, without window titles.
- The keyboard tap takes only F3 combinations. It also notices ⌘-Tab, ⌘W, ⌘M, ⌘Q and ⌘H, to know which app comes forward next. A second tap follows left clicks and drags, to notice when you move a window; while you do, it also waits for Esc, ⌘ and ⌥. No key is recorded.

CenterFrame uses six private macOS calls: one identifies a window, five find and move windows across desktops. They are named, with the reasons, in [DECISIONS D6](docs/DECISIONS.md). If a macOS update removes one, the app won't start until there is a version without it.

## Works with

- **Used on:** one MacBook Pro 16" (Apple silicon) with macOS 27. Mostly on the MacBook alone; the monitor features have had less testing.
- **Not tested:** macOS 14 to 26, Intel Macs, more than one external monitor, other MacBook sizes.

If it works or breaks on your setup, [tell me](../../issues/new/choose). This list grows with your reports.

## Shortcuts

| Keys | Action |
|---|---|
| F3 | Front window into the frame, again: to the MacBook |
| ⇧F3 | Front window onto a shelf (on the MacBook alone: into a tab) |
| ⌃⇧F3 | Focus mode |
| ⌃⌥← / ⌃⌥→ | Left or right half |
| ⌃⌥↑ / ⌃⌥↓ | Upper or lower half, the width stays |
| ⌃⌥⌫ | Almost maximized |
| ⌃⌥⌘0 | Bring every window back on screen |

F3 is normally Mission Control. CenterFrame takes the key only while a display with a frame is there and a normal window is in front. Otherwise F3 does what it always did. The shortcuts are fixed for now.

## Updates and bugs

CenterFrame never phones home, so it cannot tell you about updates. To hear about them: **Watch › Custom › Releases** at the top of this page.

Found a bug? [Open an issue](../../issues/new/choose). If windows ever seem gone, press ⌃⌥⌘0 or quit CenterFrame: both bring everything back on screen.

**Not planned:** tiling layouts, accounts, sync, an update checker.

## How it was built

I am not a programmer. AI agents wrote CenterFrame against a written [spec](docs/SPEC.md), a [decision log](docs/DECISIONS.md) and a [catalog of macOS behaviour](docs/MACOS.md). My part was the idea, the taste, testing on the device, and saying no. The longer version: [How it was built](docs/HOW-IT-WAS-BUILT.md).

## License

[MIT](LICENSE)
