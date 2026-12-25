/// Window stacking checks that need no AppKit.
public enum WindowOrder {
    /// True when `upper` comes before `lower` in `frontToBack` and every window between them
    /// belongs to `ownPID` (our own tabs and panels do not count). False when either is missing,
    /// the order is wrong, or a foreign window lies between.
    public static func isJustAbove(_ upper: Int, _ lower: Int, in frontToBack: [(id: Int, pid: Int32)], ownPID: Int32) -> Bool {
        guard let u = frontToBack.firstIndex(where: { $0.id == upper }),
              let l = frontToBack.firstIndex(where: { $0.id == lower }), u < l else { return false }
        return frontToBack[(u + 1)..<l].allSatisfy { $0.pid == ownPID }
    }
}
