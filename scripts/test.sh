#!/usr/bin/env bash
# Runs the test suite with only the Command Line Tools (no Xcode).
# The CLT need explicit paths for the Testing framework and its macro plug-in; without the
# plug-in path the build fails at random with "plugin for module 'TestingMacros' not found".
# Pass CF_CORE_ONLY=1 to build and test only the Core.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CLT=/Library/Developer/CommandLineTools
FW="$CLT/Library/Developer"
args=()
if [[ -d "$FW/Frameworks/Testing.framework" ]]; then
    args+=(-Xswiftc "-F$FW/Frameworks" -Xswiftc -plugin-path -Xswiftc "$CLT/usr/lib/swift/host/plugins/testing"
           -Xlinker -rpath -Xlinker "$FW/Frameworks" -Xlinker -rpath -Xlinker "$FW/usr/lib")
fi
swift test --package-path "$ROOT" ${args[@]+"${args[@]}"} "$@"
