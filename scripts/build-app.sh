#!/bin/bash
# Builds Hideous.app into ./build. Needs Xcode or the Xcode Command Line Tools.
# Usage: scripts/build-app.sh [debug|release]   (default: release)
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# Native build system: the newer default (swiftbuild) fails to start with some
# Command Line Tools installs ("Unknown error parsing property list"), even on an
# empty package. Override with SWIFT_BUILD_SYSTEM=swiftbuild if yours works.
BS="${SWIFT_BUILD_SYSTEM:-native}"
swift build -c "$CONFIG" --build-system "$BS"
BIN="$(swift build -c "$CONFIG" --build-system "$BS" --show-bin-path)/Hideous"

APP="$ROOT/build/Hideous.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Hideous"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Sign with the local identity from scripts/make-signing-cert.sh when it exists, so
# macOS keeps Accessibility permission across rebuilds. Otherwise sign ad hoc, which
# still runs locally but makes macOS ask for permissions again after each build.
IDENTITY="Hideous Local Signing"
if security find-identity 2>/dev/null | grep -q "$IDENTITY"; then
    codesign --force --deep --sign "$IDENTITY" "$APP"
else
    codesign --force --deep --sign - "$APP"
fi

echo "Built $APP"
echo "Run it with: open \"$APP\""
