#!/bin/bash
# Builds Hideous.app into ./build. Needs Xcode or the Xcode Command Line Tools.
# Usage: scripts/build-app.sh [debug|release]   (default: release)
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Hideous"

APP="$ROOT/build/Hideous.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Hideous"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"

# Ad-hoc signature so macOS will run it locally.
codesign --force --deep --sign - "$APP"

echo "Built $APP"
echo "Run it with: open \"$APP\""
