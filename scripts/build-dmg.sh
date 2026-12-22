#!/bin/zsh
# Builds dist/Dolly-<version>.dmg: Dolly.app plus a link to /Applications.
# Usage: scripts/build-dmg.sh            (version from Resources/Info.plist)
#        VERSION=1.2.3 scripts/build-dmg.sh
set -euo pipefail
ROOT="${0:A:h:h}"
cd "$ROOT"

VERSION="${VERSION:-$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)}"
export VERSION
scripts/build-app.sh release

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R dist/Dolly.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp LICENSE "$STAGE/LICENSE.txt"

DMG="dist/Dolly-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -volname "Dolly $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
shasum -a 256 "$DMG"
echo "Built $DMG"
