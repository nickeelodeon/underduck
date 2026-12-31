#!/bin/bash
# Runs the audio self-test (about two minutes, with quiet beeps) and prints the report.
# Optional argument: "latency", "lifecycle", "short", "recover", "call", "restore", "switch" or "start" to run just that part.
set -euo pipefail
cd "$(dirname "$0")/.."
# "soak 120" runs for 120 minutes and needs the output muted. Run the app directly for that, as this script stops waiting sooner.
# Uses its own copy of the app, so one you have open keeps running.
./scripts/build.sh build/probe | grep -E "error|Built"
OUT="$PWD/build/probe.txt"; rm -f "$OUT"
open -n "build/probe/Underduck.app" --args --probe "$OUT" "$@"
for i in $(seq 400); do
  [ -f "$OUT" ] && { cat "$OUT"; exit; }
  [ "$i" -gt 10 ] && ! pgrep -f "build/probe/Underduck.app/Contents/MacOS/Underduck --probe" >/dev/null && [ ! -f "$OUT" ] && { echo "The self-test crashed"; exit 1; }
  sleep 0.5
done
echo "No report after 200 seconds"; exit 1
