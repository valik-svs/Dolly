#!/bin/zsh
# Renders Resources/AppIcon.icns (and docs/icon.png) from scripts/make-icon.swift.
set -euo pipefail
ROOT="${0:A:h:h}"
cd "$ROOT"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
SET="$WORK/AppIcon.iconset"
mkdir -p "$SET" docs

# Render every size directly so small sizes stay crisp.
for s in 16 32 128 256 512; do
  xcrun swift scripts/make-icon.swift "$SET/icon_${s}x${s}.png" "$s" >/dev/null
  xcrun swift scripts/make-icon.swift "$SET/icon_${s}x${s}@2x.png" "$((s * 2))" >/dev/null
done
iconutil -c icns "$SET" -o Resources/AppIcon.icns
cp "$SET/icon_256x256@2x.png" docs/icon.png
echo "Wrote Resources/AppIcon.icns and docs/icon.png"
