#!/usr/bin/env bash
#
# Redraw the in-app icon images (AppGlyph: About, Settings, Updates, menu panel)
# from the app icon, so they always match it.
#
# The icon itself is OpenCaffeine/Resources/AppIcon.icon: edit its SVG layers by
# hand or open it in Icon Composer. Xcode compiles it into the app; run this
# script afterwards to refresh the in-app copies. Needs Xcode 26 or later.
#
# Usage:  Scripts/render-app-glyph.sh
set -euo pipefail
cd "$(dirname "$0")/.."

ICON="OpenCaffeine/Resources/AppIcon.icon"
GLYPH="OpenCaffeine/Resources/Assets.xcassets/AppGlyph.imageset"
# Icon Composer's own ictool; the one in Developer/usr/bin only answers as actool.
ICTOOL="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
[ -x "$ICTOOL" ] || { echo "✗ Icon Composer not found in the selected Xcode ($(xcode-select -p)); 26 or later has it." >&2; exit 1; }

# The largest use is 104 pt (About), so 128 pt at 1x and 2x is enough.
for scale in 1 2; do
    output="$GLYPH/app-glyph@${scale}x.png"
    rm -f "$output"  # ictool can fail and still exit 0
    "$ICTOOL" "$ICON" --export-image --output-file "$output" \
        --platform macOS --rendition Default --width 128 --height 128 --scale "$scale" >/dev/null
    [ -s "$output" ] || { echo "✗ ictool drew nothing for $output" >&2; exit 1; }
    echo "✓ $output"
done
