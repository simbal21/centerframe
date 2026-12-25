import AppKit
@preconcurrency import ScreenCaptureKit
import CenterFrameCore

/// macOS keeps a 1 pt column of a window parked in the bottom-right corner on screen (MACOS.md fact 68). This
/// covers it with the matching slice of that screen's desktop picture, in a click-through panel
/// ordered just above the parked window (other windows above it still cover both). Only while
/// something is parked there.
///
/// The slice is a still of the desktop picture itself, taken with ScreenCaptureKit (Screen
/// Recording, DECISIONS D3: in memory only): just the wallpaper layer, no app windows and
/// no desktop icons. CenterFrame never reads the picture file (it may lie in a protected folder,
/// and reading it would ask for access). Without Screen Recording there is simply no cover.
@MainActor
final class CornerCoverController {
    private var panels: [CGWindowID: NSPanel] = [:]
    /// Stills by display, wallpaper and slice, so a check every few seconds captures nothing new.
    private var stills: [String: CGImage] = [:]
    private var capturing: Set<String> = []

    /// `parked`: the hidden windows and where the window server has them now.
    func update(parked: [(id: CGWindowID, frame: ScreenRect)]) {
        let allowed = CGPreflightScreenCaptureAccess()
        var keep: Set<CGWindowID> = []
        for (id, frame) in parked where allowed {
            guard let screen = screen(showing: frame),
                  let slice = visibleSlice(of: frame, on: screen) else { continue }
            keep.insert(id)
            let panel = panels[id] ?? makePanel()
            panels[id] = panel
            panel.setFrame(slice, display: false)
            let key = cacheKey(screen: screen, slice: slice)
            if let still = stills[key] {
                panel.contentView?.layer?.contents = still
                panel.order(.above, relativeTo: Int(id))
            } else {
                // No still yet: no cover until it arrives (never a wrong colour).
                panel.orderOut(nil)
                capture(key: key, screen: screen, slice: slice)
            }
        }
        for (id, panel) in panels where !keep.contains(id) {
            panel.orderOut(nil)
            panels[id] = nil
        }
        if panels.isEmpty { stills.removeAll() }
    }

    func stop() { update(parked: []) }

    private func cacheKey(screen: NSScreen, slice: CGRect) -> String {
        let picture = NSWorkspace.shared.desktopImageURL(for: screen)?.absoluteString ?? "-"   // the path only, never the file
        return "\(displayID(of: screen))|\(picture)|\(Int(slice.minX)),\(Int(slice.minY)),\(Int(slice.height))"
    }

    private func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// A still of just the wallpaper under `slice` (bottom-left coordinates).
    private func capture(key: String, screen: NSScreen, slice: CGRect) {
        guard !capturing.contains(key) else { return }
        capturing.insert(key)
        let id = displayID(of: screen)
        // The slice in the display's own top-left points (ScreenCaptureKit's source rect).
        let height = Screens.primaryHeight
        let source = Coordinates.local(Coordinates.flipped(ScreenRect(slice), primaryHeight: height),
                                       in: Coordinates.flipped(ScreenRect(screen.frame), primaryHeight: height)).cgRect
        let scale = screen.backingScaleFactor
        // A capture that never answers must not keep this slice without a cover until relaunch:
        // after 5 s it may be asked for again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            MainActor.assumeIsolated { _ = self?.capturing.remove(key) }
        }
        Task { [weak self] in
            let image = await Self.wallpaperStill(displayID: id, source: source, scale: scale)
            guard let self else { return }
            self.capturing.remove(key)
            guard let image else { return }
            self.stills[key] = image
            Log.safety.debug("corner cover: wallpaper slice captured")
        }
    }

    nonisolated private static func wallpaperStill(displayID: CGDirectDisplayID, source: CGRect, scale: CGFloat) async -> CGImage? {
        do {
            // The list shared with the Genie stills (fact 162); it includes off-screen windows.
            let content = try await ShareableContent.current { $0.displays.contains { $0.displayID == displayID } }
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else { return nil }
            // The desktop picture lies at the desktop window level; the icons are 20 levels up.
            let desktopLevel = Int(CGWindowLevelForKey(.desktopWindow))
            let wallpaper = content.windows.filter {
                $0.isOnScreen && $0.windowLayer <= desktopLevel + 1 && $0.frame.intersects(display.frame)
            }
            guard !wallpaper.isEmpty else { return nil }
            let filter = SCContentFilter(display: display, including: wallpaper)
            let config = SCStreamConfiguration()
            config.sourceRect = source
            config.width = max(Int((source.width * scale).rounded()), 1)
            config.height = max(Int((source.height * scale).rounded()), 1)
            config.showsCursor = false
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            return nil
        }
    }

    /// The screen a corner-parked window touches (bottom-left coordinates).
    private func screen(showing frame: ScreenRect) -> NSScreen? {
        let rect = Coordinates.flipped(frame, primaryHeight: Screens.primaryHeight).cgRect
        return NSScreen.screens.first { !$0.frame.intersection(rect).isNull && $0.frame.intersection(rect).width > 0 }
    }

    /// The part of the window still on screen: exactly the leftover column, 1 pt wide and as tall
    /// as macOS lifted the window (up to ~127 pt for a window parked at its real size, fact 68).
    private func visibleSlice(of frame: ScreenRect, on screen: NSScreen) -> CGRect? {
        let rect = Coordinates.flipped(frame, primaryHeight: Screens.primaryHeight).cgRect
        let part = screen.frame.intersection(rect)
        guard !part.isNull, part.width > 0, part.height > 0, part.width <= 4 else { return nil }
        return CGRect(x: screen.frame.maxX - 1, y: part.minY, width: 1, height: part.height)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = true
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .normal
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        let view = NSView()
        view.wantsLayer = true
        view.layer?.contentsGravity = .resize
        panel.contentView = view
        // Never shows up in CenterFrame's own pictures of the wallpaper.
        panel.sharingType = .none
        return panel
    }
}
