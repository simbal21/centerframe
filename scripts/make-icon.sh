#!/usr/bin/env bash
# Draws the app icon (scripts/make-icon.swift) and turns it into Resources/AppIcon.icns.
# Only needed when the icon's drawing changes; the .icns is checked in and build-app.sh copies it.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
swift "$ROOT/scripts/make-icon.swift" "$WORK/AppIcon.iconset"
iconutil -c icns -o "$ROOT/Resources/AppIcon.icns" "$WORK/AppIcon.iconset"
echo "Wrote $ROOT/Resources/AppIcon.icns"
