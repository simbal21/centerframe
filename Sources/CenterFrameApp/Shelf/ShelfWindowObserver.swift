import AppKit

/// Watches the shelved windows through Accessibility, one observer per app: a window destroyed
/// (closed, or its element rebuilt by the app, fact 16), minimized, moved or resized (by
/// anything: CenterFrame, the user, macOS tiling, its app; the shelf sorts that out), and the
/// focused window of an app changing (a click on a back card shuffles its stack). Keeps each window's
/// element. The notifications arrive on the main run loop; registering them asks the app, so
/// that runs on the worker, in order.
@MainActor
final class ShelfWindowObserver {
    var onDestroyed: ((CGWindowID) -> Void)?
    var onMinimized: ((CGWindowID) -> Void)?
    var onMoved: ((CGWindowID) -> Void)?
    var onFocusChanged: (() -> Void)?

    private let worker: WindowWorker
    private var observers: [pid_t: AXObserver] = [:]
    private var watched: [CGWindowID: (element: AXUIElement, pid: pid_t)] = [:]
    /// Registrations go to the worker one after another, in the order they were asked for.
    private var registrations: Task<Void, Never>?

    init(worker: WindowWorker) {
        self.worker = worker
    }

    /// A shelved window's Accessibility element, as noted when it was parked.
    func element(of id: CGWindowID) -> AXUIElement? { watched[id]?.element }

    func ref(of id: CGWindowID) -> WindowRef? {
        watched[id].map { WindowRef(element: $0.element, pid: $0.pid, windowID: id) }
    }

    func watch(_ window: WindowRef, id: CGWindowID) {
        watched[id] = (window.element, window.pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        if observers[window.pid] == nil {
            var observer: AXObserver?
            guard AXObserverCreate(window.pid, shelfObserverCallback, &observer) == .success, let observer else { return }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
            observers[window.pid] = observer
            register(observer, AXUIElementCreateApplication(window.pid), [kAXFocusedWindowChangedNotification], refcon: refcon)
        }
        if let observer = observers[window.pid] {
            register(observer, window.element, Self.windowNotifications, refcon: refcon)
        }
    }

    private nonisolated static let windowNotifications = [kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification,
                                              kAXMovedNotification, kAXResizedNotification]

    /// Stops watching a window; its app's observer goes with the app's last watched window.
    func unwatch(_ id: CGWindowID) {
        guard let entry = watched.removeValue(forKey: id), let observer = observers[entry.pid] else { return }
        let box = Registration(observer: observer, element: entry.element, refcon: nil)
        enqueue {
            for name in Self.windowNotifications { AXObserverRemoveNotification(box.observer, box.element, name as CFString) }
        }
        removeObserverIfUnused(for: entry.pid)
    }

    /// An app quit: its windows and its observer are gone (no Accessibility calls on them).
    func appQuit(_ pid: pid_t, windows ids: [CGWindowID]) {
        for id in ids { watched[id] = nil }
        removeObserver(for: pid)
    }

    private func removeObserverIfUnused(for pid: pid_t) {
        if !watched.values.contains(where: { $0.pid == pid }) { removeObserver(for: pid) }
    }

    private func removeObserver(for pid: pid_t) {
        guard let observer = observers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    /// Carries the CF objects of one registration to the worker (they are thread-safe).
    private struct Registration: @unchecked Sendable {
        let observer: AXObserver
        let element: AXUIElement
        let refcon: UnsafeMutableRawPointer?
    }

    private func register(_ observer: AXObserver, _ element: AXUIElement, _ names: [String], refcon: UnsafeMutableRawPointer) {
        let box = Registration(observer: observer, element: element, refcon: refcon)
        enqueue {
            for name in names { AXObserverAddNotification(box.observer, box.element, name as CFString, box.refcon) }
        }
    }

    private func enqueue(_ body: @escaping @Sendable () -> Void) {
        let previous = registrations
        let worker = worker
        registrations = Task {
            await previous?.value
            await worker.perform(body)
        }
    }

    fileprivate func destroyed(_ element: AXUIElement) {
        guard let (id, entry) = watched.first(where: { CFEqual($0.value.element, element) }) else { return }
        watched[id] = nil
        // Its app's observer goes with its last watched window.
        removeObserverIfUnused(for: entry.pid)
        onDestroyed?(id)
    }

    fileprivate func minimized(_ element: AXUIElement) {
        guard let id = watched.first(where: { CFEqual($0.value.element, element) })?.key else { return }
        onMinimized?(id)
    }

    fileprivate func moved(_ element: AXUIElement) {
        guard let id = watched.first(where: { CFEqual($0.value.element, element) })?.key else { return }
        onMoved?(id)
    }

    fileprivate func focusChanged() { onFocusChanged?() }
}

/// Accessibility calls this on the main run loop for a watched window or app.
private func shelfObserverCallback(
    _ observer: AXObserver, _ element: AXUIElement, _ notification: CFString, _ refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    // AXUIElement is a thread-safe CF object; the box only carries it into the main actor.
    struct Box: @unchecked Sendable { let element: AXUIElement; let refcon: UnsafeMutableRawPointer }
    let box = Box(element: element, refcon: refcon)
    func `is`(_ name: String) -> Bool { CFEqual(notification, name as CFString) }
    let focus = `is`(kAXFocusedWindowChangedNotification)
    let minimized = `is`(kAXWindowMiniaturizedNotification)
    let moved = `is`(kAXMovedNotification) || `is`(kAXResizedNotification)
    let destroyed = `is`(kAXUIElementDestroyedNotification)
    MainActor.assumeIsolated {
        let watcher = Unmanaged<ShelfWindowObserver>.fromOpaque(box.refcon).takeUnretainedValue()
        if focus {
            watcher.focusChanged()
        } else if minimized {
            watcher.minimized(box.element)
        } else if moved {
            watcher.moved(box.element)
        } else if destroyed {
            watcher.destroyed(box.element)
        }
    }
}
