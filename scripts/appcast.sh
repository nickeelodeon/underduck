#!/bin/bash
# Create a signed Sparkle feed beside a release ZIP. Do not publish until the ZIP is public.
set -euo pipefail
cd "$(dirname "$0")/.."
D=build/release
info="$D/Underduck.app/Contents/Info.plist"
version=$(plutil -extract CFBundleVersion raw "$info")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
zip="Underduck-$version.zip"
(cd "$D" && shasum -a 256 -c "$zip.sha256")
tools=.build/ud-sparkle/bin
account=app.underduck.Underduck
# One signing invocation handles the ZIP and feed together.
tmp=$(mktemp -d "$D/feed.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
cp "$D/$zip" "$tmp/"
prefix="https://github.com/nickeelodeon/underduck/releases/download/v$version/"
"$tools/generate_appcast" --account "$account" --maximum-deltas 0 --download-url-prefix "$prefix" "$tmp"
node --input-type=module - "$tmp/appcast.xml" "$prefix$zip" "$D/$zip" <<'JS'
import { readFileSync as read } from 'node:fs'
import { checkFeed, updateKey } from './site/appcast.mjs'
const [, , path, url, zip] = process.argv
checkFeed(read(path), updateKey, url, read(zip))
JS
mv "$tmp/appcast.xml" "$D/appcast.xml"
