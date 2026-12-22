#!/bin/zsh
# Builds Dolly.app into ./dist. Usage: scripts/build-app.sh [debug|release]
# Release builds are universal (arm64 + x86_64). VERSION=1.2.3 sets the app version.
set -euo pipefail

CONFIG="${1:-release}"
ROOT="${0:A:h:h}"
cd "$ROOT"

# Always use Xcode's toolchain (a swiftly toolchain in PATH may not match the SDK).
SWIFT=(xcrun swift build -c "$CONFIG")
if [[ "$CONFIG" == release ]]; then
  SWIFT+=(--arch arm64 --arch x86_64)
fi

"${SWIFT[@]}" --product Dolly
"${SWIFT[@]}" --product DollyLauncher
BIN="$("${SWIFT[@]}" --show-bin-path)"

APP="$ROOT/dist/Dolly.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Dolly" "$APP/Contents/MacOS/Dolly"
cp "$BIN/DollyLauncher" "$APP/Contents/Resources/DollyLauncher"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Resources/changelog.json" "$APP/Contents/Resources/"
cp -R "$ROOT/Resources/Localizations" "$APP/Contents/Resources/"
if [[ -n "${VERSION:-}" ]]; then
  plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
  plutil -replace CFBundleVersion -string "$VERSION" "$APP/Contents/Info.plist"
fi

# Ad-hoc signature. The launcher is signed on its own first: it gets copied into every shortcut.
codesign --force --sign - --options runtime "$APP/Contents/Resources/DollyLauncher"
codesign --force --sign - "$APP"

echo "Built $APP"
