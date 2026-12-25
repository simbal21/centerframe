#!/usr/bin/env bash
# Builds build/CenterFrame.app from the Swift package and signs it. Version: CenterFrameInfo.version
# (Core); build number: the commit count.
#
# Environment:
#   CF_SIGN_IDENTITY  codesign identity. Default: "CenterFrame Local Signing" when that identity is in
#                     the keychain (scripts/create-signing-identity.sh), else "-" (ad-hoc). Ad-hoc builds
#                     make macOS forget the Accessibility permission after every rebuild.
#   CF_ARCHS          architectures to build. Default "arm64 x86_64" (universal) with Xcode; with only
#                     the Command Line Tools installed, the Mac's own architecture (universal builds
#                     need Xcode's build system).
#   CF_CONFIG         release (default) or debug.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LOCAL_IDENTITY="CenterFrame Local Signing"
if [[ -n "${CF_SIGN_IDENTITY:-}" ]]; then
    IDENTITY="$CF_SIGN_IDENTITY"
elif security find-identity -v -p codesigning 2>/dev/null | grep -q "\"$LOCAL_IDENTITY\""; then
    IDENTITY="$LOCAL_IDENTITY"
else
    IDENTITY="-"
fi
if [[ -n "${CF_ARCHS:-}" ]]; then
    ARCHS="$CF_ARCHS"
elif [[ "$(xcode-select -p 2>/dev/null)" == *CommandLineTools* ]]; then
    ARCHS="$(uname -m)"
else
    ARCHS="arm64 x86_64"
fi
CONFIG="${CF_CONFIG:-release}"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "build-app.sh needs macOS." >&2
    exit 1
fi

arch_args=()
for arch in $ARCHS; do arch_args+=(--arch "$arch"); done
build_args=(--package-path "$ROOT" -c "$CONFIG" --product CenterFrame "${arch_args[@]}")

swift build "${build_args[@]}"
BIN_DIR="$(swift build "${build_args[@]}" --show-bin-path)"

VERSION="$(sed -nE 's/.*static let version = "([^"]+)".*/\1/p' "$ROOT/Sources/CenterFrameCore/CenterFrameCore.swift")"
if [[ -z "$VERSION" ]]; then
    echo "Could not read the version from CenterFrameCore.swift." >&2
    exit 1
fi
BUILD_NUMBER="$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 0)"

APP="$ROOT/build/CenterFrame.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/CenterFrame" "$APP/Contents/MacOS/CenterFrame"
# Drop the debug entries: they hold the full paths of the folder it was built in.
strip -S "$APP/Contents/MacOS/CenterFrame"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
# The icon is drawn by scripts/make-icon.sh and checked in (Info.plist: CFBundleIconFile AppIcon).
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"

# Hardened runtime, no entitlements: CenterFrame needs no network, camera, files or other capabilities.
# The designated requirement is what macOS ties the Accessibility grant to. For a self-signed
# identity codesign falls back to the build's cdhash, which changes with every build and loses
# the grant each time (seen 2026-11-05). So name the bundle id and the certificate explicitly.
sign_args=(--force --options runtime --timestamp=none --sign "$IDENTITY")
if [[ "$IDENTITY" != "-" ]]; then
    CERT_SHA1="$(security find-certificate -c "$IDENTITY" -Z 2>/dev/null | awk '/SHA-1 hash:/ {print $3; exit}')"
    if [[ -z "$CERT_SHA1" ]]; then
        echo "Could not find the certificate for \"$IDENTITY\"." >&2
        exit 1
    fi
    BUNDLE_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Contents/Info.plist")"
    sign_args+=(--requirements "=designated => identifier \"$BUNDLE_ID\" and certificate leaf = H\"$CERT_SHA1\"")
fi
codesign "${sign_args[@]}" "$APP"
codesign --verify --strict --verbose=1 "$APP"

echo "Built $APP (version $VERSION, build $BUILD_NUMBER, signed with '$IDENTITY')"
