#!/bin/bash
# Fetch the universal framework, license and release tools from one pinned archive.
set -euo pipefail
cd "$(dirname "$0")/.."
version=2.11.2
sha=0510ce38ba0f7404ea1898c90eb6126990f995fca74e6d0e6145651e5896fa68
dir=.build/ud-sparkle
if [[ -f "$dir/.checksum" && "$(cat "$dir/.checksum")" == "$sha" && -d "$dir/Sparkle.xcframework" ]]; then exit 0; fi
mkdir -p .build
tmp=$(mktemp -d .build/sparkle.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-for-Swift-Package-Manager.zip" -o "$tmp/package.zip"
echo "$sha  $tmp/package.zip" | shasum -a 256 -c -
ditto -xk "$tmp/package.zip" "$tmp/package"
echo "$sha" > "$tmp/package/.checksum"
rm -rf "$dir"
mv "$tmp/package" "$dir"
