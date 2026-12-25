import AppKit

// Top-level code in main.swift runs on the main actor. `delegate` is a global, so it lives as
// long as the process (NSApplication only holds its delegate weakly, fact 122).
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// Accessory = no Dock icon; LSUIElement in Info.plist does the same for the bundle.
app.setActivationPolicy(.accessory)
// A plain kill (logout, `kill`, Ctrl-C, a closed terminal) ends CenterFrame through the normal
// quit, so windows waiting behind tabs come back first (SPEC §9).
let terminationSources = [SIGTERM, SIGINT, SIGHUP].map { number in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    // Not right here: terminate waits in a nested run loop for the shelves to put windows
    // back, and that work runs on the main queue, which is blocked while this handler runs (fact 73).
    source.setEventHandler { RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
    source.resume()
    return source
}
app.run()
