#!/bin/bash
# Builds the public download: build/release/Underduck-x.y.z.zip, for Apple silicon and Intel. Publishes nothing.
# Without an Apple Developer ID it is signed ad hoc, so people must approve it in System Settings the first time.
set -euo pipefail
cd "$(dirname "$0")/.."
D=build/release; rm -rf "$D"; mkdir -p "$D"
UNIVERSAL=1 ./scripts/build.sh "$D"
APP="$D/Underduck.app"; V=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
rm -rf "$APP/Contents/Helpers"  # only the self-test needs it
plutil -insert UnderduckRelease -bool YES "$APP/Contents/Info.plist"
cp LICENSE "$APP/Contents/Resources/"
strip -S -x "$APP/Contents/MacOS/Underduck" 2>/dev/null
codesign -f -s - "$APP"  # no custom requirement: the audio permission belongs to this exact build
codesign --verify --strict --deep "$APP"
[ "$(lipo -archs "$APP/Contents/MacOS/Underduck" | wc -w)" -eq 2 ] || { echo "Not built for both kinds of Mac"; exit 1; }
if grep -rqa "$HOME" "$APP"; then echo "The app contains your home folder path"; exit 1; fi
ditto -c -k --keepParent --norsrc "$APP" "$D/Underduck-$V.zip"
(cd "$D" && shasum -a 256 "Underduck-$V.zip" | tee "Underduck-$V.zip.sha256")
./scripts/appcast.sh
