#!/bin/bash
# Screenshots the built website into build/shots with Google Chrome: phone, laptop, and both pages.
set -euo pipefail
cd "$(dirname "$0")/.."
D="$PWD/build/shots"; mkdir -p "$D"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
shot() { perl -e 'alarm 30; exec @ARGV' "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --user-data-dir="$T/$1" --no-first-run \
  --allow-file-access-from-files --hide-scrollbars --virtual-time-budget=2500 --window-size="$3" --screenshot="$D/$1.png" "file://$PWD/site/dist/$2" >/dev/null 2>&1 || true; }
shot home index.html 1280,4100 & shot home-first index.html 1440,820 & shot updates updates.html 1280,1500 & shot home-narrow index.html 500,5200 & shot updates-narrow updates.html 500,1600 & wait
ls "$D"
