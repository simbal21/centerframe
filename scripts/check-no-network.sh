#!/usr/bin/env bash
# Fails if the code could talk to the network, start other programs or load code at runtime.
# CenterFrame promises to be local-only (docs/DECISIONS.md D2); this check makes that promise
# verifiable in CI. Works with bash 3.2 + BSD grep (macOS) and GNU grep (Linux).
#
# Usage: scripts/check-no-network.sh [repo-root]
#        scripts/check-no-network.sh --self-test
set -euo pipefail

# Identifier rules: comment-only lines are ignored, so docs can name what is banned.
IDENTIFIER_RULES=(
    'import[[:space:]]+(Network|WebKit|CFNetwork|FoundationNetworking|MultipeerConnectivity|CloudKit)([^[:alnum:]_]|$)'
    '(^|[^[:alnum:]_])(NS)?URLSession([^[:alnum:]_]|$)'
    '(^|[^[:alnum:]_])(NS)?URLRequest([^[:alnum:]_]|$)'
    '(^|[^[:alnum:]_])NSURLConnection([^[:alnum:]_]|$)'
    '(^|[^[:alnum:]_])NW(Connection|Listener|Browser|PathMonitor)([^[:alnum:]_]|$)'
    '(^|[^[:alnum:]_])CF(Socket|HTTP|Host|ReadStreamCreateForHTTP|StreamCreatePairWithSocket)'
    '(^|[^[:alnum:]_])(socket|getaddrinfo|gethostbyname)[[:space:]]*\('
    '(^|[^[:alnum:]_])Darwin\.connect([^[:alnum:]_]|$)'
    '(^|[^[:alnum:]_])Process[[:space:]]*(\(|\.run|\.launchedProcess)'
    '(^|[^[:alnum:]_])(NSTask|posix_spawn[a-z_]*|execv[a-z]*|popen)([^[:alnum:]_]|$)'
    '(^|[^[:alnum:]_.])system[[:space:]]*\('
    '(^|[^[:alnum:]_])(Darwin|Glibc|Foundation)\.system[[:space:]]*\('
    '(^|[^[:alnum:]_])(NS)?NetService(Browser)?([^[:alnum:]_]|$)'
    '(^|[^[:alnum:]_])SCNetworkReachability'
    '(^|[^[:alnum:]_])NSXPCConnection([^[:alnum:]_]|$)'
    '\.open\(.*fileURLWithPath|fileURLWithPath.*\.open\('
    '(^|[^[:alnum:]_])(openApplication|launchApplication)([^[:alnum:]_]|$)'
    '(^|[^[:alnum:]_])(dlopen|dlsym|NSAppleScript|OSAScript)([^[:alnum:]_]|$)'
    '(^|[^[:alnum:]_])Bundle[[:space:]]*\([[:space:]]*(path|url)'
    # Other ways to start programs or open documents in them, run scripts or talk to processes.
    '(^|[^[:alnum:]_])(withApplicationAt|openURLs|openFile|LSOpen[A-Za-z]*)([^[:alnum:]_]|$)'
    '(^|[^[:alnum:]_])v?fork[[:space:]]*\('
    '(^|[^[:alnum:]_])NSUser(Unix|Script|AppleScript|Automator)Task([^[:alnum:]_]|$)'
    '(^|[^[:alnum:]_])(xpc_connection_create[a-z_]*|CFMessagePortCreateRemote|AESend[A-Za-z]*|NSAppleEventDescriptor)([^[:alnum:]_]|$)'
    # A URL scheme in a string ("mailto:x", "http:" + "//..."): only System Settings links.
    '"[a-z][a-z0-9+.-]*:("|[^[:space:]])'
    '"(https?|wss?|ftps?|sftp|smb|afp|ssh|telnet|file)(:|")'
    '"(:)?//'
    # Private calls: only those named in DECISIONS D6 are allowed, see ALLOWED_TOKENS.
    '@_silgen_name'
)
# Only the System Settings links may be made into URLs and opened: these are allowed in the UI
# folder alone, and that folder may not make file URLs (so nothing there can open a file).
UI_DIR='Sources/CenterFrameApp/UI/'
OUTSIDE_UI_RULES=(
    '(^|[^[:alnum:]_])(NS)?URL(\.init)?[[:space:]]*\([[:space:]]*string:'
    '(^|[^[:alnum:]_])(NS)?URLComponents([^[:alnum:]_]|$)'
    'NSWorkspace[.[:alnum:]_]*\.open[[:space:]]*\('
)
UI_RULES=(
    '(fileURLWithPath|filePath:|FileManager)'
)
# Strict rules: also apply to comments. Any "scheme://" is a link to somewhere else.
STRICT_RULES=(
    '[A-Za-z][A-Za-z0-9+.-]*://'
)
# The only URL scheme the app may open: links into System Settings ("x-apple.systempreferences:..."),
# and the private calls of D6. Hits are re-tested with these tokens removed, so they cannot shield
# anything else on the same line.
ALLOWED_TOKENS=(
    'x-apple.systempreferences:'
    '@_silgen_name("_AXUIElementGetWindow")'
    # Tabs on every desktop with the MacBook alone (D6, maintainer 2026-12-23).
    '@_silgen_name("CGSMainConnectionID")'
    '@_silgen_name("CGSCopyManagedDisplaySpaces")'
    '@_silgen_name("CGSCopySpacesForWindows")'
    '@_silgen_name("CGSCopyWindowsWithOptionsAndTags")'
    '@_silgen_name("CGSProcessAssignToSpace")'
)
# The one process-level action allowed (D2, maintainer 2026-11-04): restoring a window set opens an app
# that is not running, through macOS. Only this exact call, only in the window-set controller.
# Like the token above it is removed before the re-test, so it shields nothing else on its line.
ALLOWED_LAUNCH_FILE='Sources/CenterFrameApp/WindowSets/WindowSets.swift'
ALLOWED_LAUNCH_TOKEN='NSWorkspace.shared.openApplication(at:'

FAILED=0

# check_rule <root> <pattern> <skip-comments: 0|1> [only-ui | outside-ui]
check_rule() {
    local root="$1" pattern="$2" skip_comments="$3" scope="${4:-}" hits rc=0 token
    # Relative paths: the folder's own path may hold a colon ("my tools : done"), which would end `file` early.
    hits="$(cd "$root" && grep -rnE --include='*.swift' --include='*.m' --include='*.c' --include='*.h' -e "$pattern" Sources)" || rc=$?
    if [ "$rc" -gt 1 ]; then
        echo "error: grep failed (exit $rc) for pattern: $pattern" >&2
        FAILED=1
        return
    fi
    [ -z "$hits" ] && return
    local hit file content stripped
    while IFS= read -r hit; do
        file="${hit%%:*}"; file="${file#"$root"/}"
        content="${hit#*:}"; content="${content#*:}"
        if [ "$skip_comments" = 1 ] && printf '%s\n' "$content" | grep -qE '^[[:space:]]*(//|\*|/\*)'; then
            continue
        fi
        case "$scope" in
            only-ui) [[ "$file" == "$UI_DIR"* ]] || continue ;;
            outside-ui) [[ "$file" == "$UI_DIR"* ]] && continue ;;
        esac
        stripped="$content"
        for token in "${ALLOWED_TOKENS[@]}"; do stripped="${stripped//"$token"/}"; done
        if [ "$file" = "$ALLOWED_LAUNCH_FILE" ]; then stripped="${stripped//"$ALLOWED_LAUNCH_TOKEN"/}"; fi
        if printf '%s\n' "$stripped" | grep -qE -e "$pattern"; then
            echo "forbidden: $hit"
            FAILED=1
        fi
    done <<< "$hits"
}

scan() {
    local root="$1" rule manifest
    FAILED=0
    if [ ! -d "$root/Sources" ] || [ ! -f "$root/Package.swift" ]; then
        echo "error: not a CenterFrame repo root: $root" >&2
        return 2
    fi
    for rule in "${IDENTIFIER_RULES[@]}"; do check_rule "$root" "$rule" 1; done
    for rule in "${STRICT_RULES[@]}"; do check_rule "$root" "$rule" 0; done
    for rule in "${OUTSIDE_UI_RULES[@]}"; do check_rule "$root" "$rule" 1 outside-ui; done
    for rule in "${UI_RULES[@]}"; do check_rule "$root" "$rule" 1 only-ui; done
    for manifest in "$root"/Package*.swift; do
        if grep -vE '^[[:space:]]*//' "$manifest" | grep -qE '\.package[[:space:]]*\('; then
            echo "forbidden: $manifest declares a third-party dependency"
            FAILED=1
        fi
    done
    return "$FAILED"
}

self_test() {
    local case_file expect name result
    SELFTEST_TMP="$(mktemp -d)"; tmp="$SELFTEST_TMP"
    trap 'rm -rf "$SELFTEST_TMP"' EXIT
    mkdir -p "$tmp/Sources/X"
    echo '// let package = Package(name: "X")' > "$tmp/Package.swift"
    case_file="$tmp/Sources/X/case.swift"

    # name|expect(pass/fail)|code
    while IFS='|' read -r name expect code; do
        [ -z "$name" ] && continue
        printf '%s\n' "$code" > "$case_file"
        if scan "$tmp" >/dev/null 2>&1; then result=pass; else result=fail; fi
        if [ "$result" != "$expect" ]; then
            echo "self-test failed: '$name' expected $expect, got $result" >&2
            exit 1
        fi
    done <<'CASES'
clean|pass|let x = 1
settings link outside UI|fail|let u = URL(string: "x-apple.systempreferences:com.apple.preference.security")
settings text|pass|let s = "x-apple.systempreferences:com.apple.preference.security"
comment naming API|pass|// never use URLSession here
connect method|pass|func connect(to display: Int) {}
NSStatusBar.system|pass|let bar = NSStatusBar.system
member named system|pass|let style = Style.system(size: 34)
libc system|fail|_ = system("curl x")
Darwin.system|fail|_ = Darwin.system("curl x")
Glibc.system|fail|_ = Glibc.system("curl x")
Foundation.system|fail|_ = Foundation.system("curl x")
NetService|fail|let s = NetService(domain: "", type: "", name: "")
NSNetServiceBrowser|fail|let b = NSNetServiceBrowser()
NetServiceBrowser|fail|let b = NetServiceBrowser()
SCNetworkReachability|fail|let r = SCNetworkReachabilityCreateWithName(nil, "x")
dlsym|fail|let f = dlsym(h, "x")
NSXPCConnection|fail|let c = NSXPCConnection(serviceName: "x")
open file URL|fail|NSWorkspace.shared.open(URL(fileURLWithPath: "/bin/ls"))
open then file URL|fail|_ = u.open(); let f = URL(fileURLWithPath: "/x")
file URL alone|pass|let f = URL(fileURLWithPath: "/x")
system method|pass|let s = Foundation.systemUptime
URLSession|fail|let s = URLSession.shared
NSURLSession|fail|NSURLSession *s = nil;
import Network|fail|import Network
Process.run|fail|try Process.run(u, arguments: [])
Process init|fail|let p = Process()
openApplication|fail|NSWorkspace.shared.openApplication(at: u, configuration: c)
dlopen|fail|let h = dlopen("x", 0)
Bundle url|fail|let b = Bundle(url: u)
CFHTTP|fail|let r = CFReadStreamCreateForHTTPRequest(nil, m)
https|fail|let u = URL(string: "https://example.com")
ftp|fail|let u = URL(string: "ftp://example.com")
url in comment|fail|/// See https://example.com
allowlist bypass|fail|URLSession.shared.dataTask(with: URL(string: "x-apple.systempreferences:a")!)
launchApplication|fail|NSWorkspace.shared.launchApplication("TextEdit")
open with app|fail|NSWorkspace.shared.open([u], withApplicationAt: a, configuration: c)
LSOpen|fail|LSOpenCFURLRef(u, nil)
fork|fail|let p = fork()
vfork|fail|let p = vfork ()
NSUserUnixTask|fail|let t = try NSUserUnixTask(url: u)
NSUserAppleScriptTask|fail|let t = try NSUserAppleScriptTask(url: u)
xpc|fail|let c = xpc_connection_create_mach_service("x", nil, 0)
message port|fail|let p = CFMessagePortCreateRemote(nil, "x" as CFString)
Apple event|fail|let e = NSAppleEventDescriptor(eventClass: 1, eventID: 2, targetDescriptor: nil, returnID: 0, transactionID: 0)
scheme glued|fail|let s = "http:" + "//example.com"
scheme name glued|fail|let s = "https" + "://" + host
slashes glued|fail|let s = scheme + "//" + host
mailto|fail|let s = "mailto:x@y.z"
other private call|fail|@_silgen_name("CGSSetWindowAlpha")
the one private call|pass|@_silgen_name("_AXUIElementGetWindow")
the desktop call|pass|@_silgen_name("CGSProcessAssignToSpace")
another desktop call|fail|@_silgen_name("CGSProcessAssignToAllSpaces")
private call plus|fail|@_silgen_name("_AXUIElementGetWindow") @_silgen_name("CGSFoo")
log text with colon|pass|Log.tabs.notice("tab: window moved")
URL from variable|fail|let u = URL(string: text)
URL init|fail|let us = ["x-apple.systempreferences:a"].compactMap(URL.init(string:))
URLComponents|fail|var c = URLComponents()
open outside UI|fail|NSWorkspace.shared.open(url)
Darwin open|pass|let d = Darwin.open(path, O_EVTONLY)
CASES

    # The window-set launch: allowed exactly there, as exactly that call; nowhere else.
    mkdir -p "$tmp/Sources/CenterFrameApp/WindowSets"
    sets_file="$tmp/Sources/CenterFrameApp/WindowSets/WindowSets.swift"
    printf 'let x = 1\n' > "$case_file"
    while IFS='|' read -r name expect code; do
        [ -z "$name" ] && continue
        printf '%s\n' "$code" > "$sets_file"
        if scan "$tmp" >/dev/null 2>&1; then result=pass; else result=fail; fi
        if [ "$result" != "$expect" ]; then
            echo "self-test failed: '$name' expected $expect, got $result" >&2
            exit 1
        fi
    done <<'CASES'
window-set launch|pass|NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
other launcher there|fail|NSWorkspace.shared.launchApplication(at: url)
launch plus process|fail|NSWorkspace.shared.openApplication(at: u, configuration: c); try Process.run(u, arguments: [])
other receiver there|fail|workspace.openApplication(at: url, configuration: configuration)
CASES
    rm -f "$sets_file"

    # The UI folder: settings links may be made and opened there, file URLs may not.
    mkdir -p "$tmp/Sources/CenterFrameApp/UI"
    ui_file="$tmp/Sources/CenterFrameApp/UI/Settings.swift"
    while IFS='|' read -r name expect code; do
        [ -z "$name" ] && continue
        printf '%s\n' "$code" > "$ui_file"
        if scan "$tmp" >/dev/null 2>&1; then result=pass; else result=fail; fi
        if [ "$result" != "$expect" ]; then
            echo "self-test failed: '$name' expected $expect, got $result" >&2
            exit 1
        fi
    done <<'CASES'
settings URLs|pass|static let urls = ["x-apple.systempreferences:a"].compactMap(URL.init(string:))
open a settings URL|pass|for url in Self.urls where NSWorkspace.shared.open(url) { return }
file URL in UI|fail|let f = URL(fileURLWithPath: "/Applications/X.app")
file manager in UI|fail|let f = FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask)
other scheme in UI|fail|let u = URL(string: "x-apple.findmy:")
CASES
    # A file URL made on one line and opened on the next, in the UI folder: the folder rule.
    printf '%s\n' 'let f = URL(fileURLWithPath: p)' 'NSWorkspace.shared.open(f)' > "$ui_file"
    if scan "$tmp" >/dev/null 2>&1; then echo "self-test failed: file URL opened in the UI folder passed" >&2; exit 1; fi
    rm -f "$ui_file"
    printf '%s\n' 'NSWorkspace.shared.openApplication(at: url, configuration: configuration)' > "$case_file"
    if scan "$tmp" >/dev/null 2>&1; then echo "self-test failed: launch outside the window-set file passed" >&2; exit 1; fi

    printf 'let x = 1\n' > "$case_file"
    echo '    .package(url: "x", from: "1.0.0"),' > "$tmp/Package.swift"
    if scan "$tmp" >/dev/null 2>&1; then echo "self-test failed: dependency not caught" >&2; exit 1; fi
    echo '// no deps' > "$tmp/Package.swift"
    echo '.package(url: "x", from: "1.0.0")' > "$tmp/Package@swift-6.0.swift"
    if scan "$tmp" >/dev/null 2>&1; then echo "self-test failed: versioned manifest not caught" >&2; exit 1; fi
    if scan "$tmp/does-not-exist" >/dev/null 2>&1; then echo "self-test failed: missing root passed" >&2; exit 1; fi
    echo "self-test passed"
}

if [ "${1:-}" = "--self-test" ]; then
    self_test
    exit 0
fi

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
if scan "$ROOT"; then
    echo "Local-only check passed: no network, process or dynamic-loading APIs (only the window-set app launch), no third-party dependencies."
else
    echo "Local-only check failed. See docs/DECISIONS.md (D2)." >&2
    exit 1
fi
