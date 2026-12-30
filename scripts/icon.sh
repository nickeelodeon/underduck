#!/bin/bash
# Turns assets/icon.svg into assets/Underduck.icns. Needs Google Chrome; only run it after changing the drawing.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
{ echo '<body style="margin:0">'; cat assets/icon.svg; } > "$T/i.html"
perl -e 'alarm 30; exec @ARGV' "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --user-data-dir="$T/c" --no-first-run \
  --hide-scrollbars --default-background-color=00000000 --window-size=1024,1024 --screenshot="$T/i.png" "file://$T/i.html" >/dev/null 2>&1 || true
[ -s "$T/i.png" ] || { echo "Rendering failed"; exit 1; }
mkdir "$T/u.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s "$T/i.png" --out "$T/u.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$T/i.png" --out "$T/u.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$T/u.iconset" -o assets/Underduck.icns
echo "Wrote assets/Underduck.icns"
