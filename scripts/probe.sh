#!/bin/bash
# Runs the audio self-test (about two minutes, with quiet beeps) and prints the report.
# Optional argument: "latency", "lifecycle", "short", "call", "restore", "switch" or "start" to run just that part.
set -euo pipefail
cd "$(dirname "$0")/.."
# Uses its own copy of the app, so one you have open keeps running.
./scripts/build.sh build/probe | grep -E "error|Built"
OUT="$PWD/build/probe.txt"; rm -f "$OUT"
open -n "build/probe/Underduck.app" --args --probe "$OUT" "$@"
for _ in $(seq 400); do [ -f "$OUT" ] && { cat "$OUT"; exit; }; sleep 0.5; done
echo "No report after 200 seconds"; exit 1
