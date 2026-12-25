import Foundation
import CenterFrameCore

/// Whether the Mac was restarted since CenterFrame last ran: window numbers start over after a
/// boot, so the shelf record must not be used then (SPEC §9, MACOS.md fact 30).
enum BootCheck {
    /// When the Mac booted (`kern.boottime`, seconds); nil when it cannot be read.
    static var bootTime: Double? {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 else { return nil }
        return Double(boot.tv_sec)
    }

    /// Compares `kern.boottime` with the one stored last time and stores the current one.
    static func isNewBoot(supportDirectory: URL) -> Bool {
        guard let current = bootTime else { return false }
        let url = supportDirectory.appendingPathComponent("last-boot")
        let stored = (try? String(contentsOf: url, encoding: .utf8)).flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try? String(Int(current)).write(to: url, atomically: true, encoding: .utf8)
        // No boot time stored yet but a record exists: use the record (it brings hidden windows
        // back) rather than throw it away.
        let record = supportDirectory.appendingPathComponent(ShelfRecordCodec.fileName)
        if stored == nil, FileManager.default.fileExists(atPath: record.path) { return false }
        return BootSession.isNew(stored: stored, current: current)
    }
}
