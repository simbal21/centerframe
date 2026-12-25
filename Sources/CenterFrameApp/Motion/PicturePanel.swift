import AppKit

/// A click-through panel for a window's picture (genie, highlight, a pinned window carried). It
/// stands exactly where it is put: AppKit moves any window whose frame reaches above the menu bar
/// down below it, and the picture's 72 pt shadow margin reaches there for every window less than
/// 105 pt below the top edge. The picture then flowed from and into a place lower than its window
/// (the window "snapped up" at the end coming out, and went in below its tab; maintainer, 2026-11-12;
/// MACOS.md fact 182).
final class PicturePanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
