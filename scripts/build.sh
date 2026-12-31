#!/bin/bash
# Builds build/Underduck.app (ad hoc signed, for this Mac only). Pass a folder to build somewhere else.
# UNIVERSAL=1 builds for Apple silicon and Intel. To make the public download, use scripts/release.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/sparkle.sh
VERSION=$(sed -nE "s/^## ([0-9]+\.[0-9]+\.[0-9]+) - .*/\1/p" docs/CHANGELOG.md | head -1)
if [ -n "${UNIVERSAL:-}" ]; then
  BIN=.build/universal; mkdir -p "$BIN"
  one() { swift build -c release --triple "$1-apple-macosx14.2" --scratch-path ".build/$1"; }
  one arm64 & ARM=$!; one x86_64; wait $ARM
  for f in Underduck ToneSource; do
    lipo -create -output "$BIN/$f" .build/arm64/release/$f .build/x86_64/release/$f
  done
else
  swift build -c release
  BIN=$(swift build -c release --show-bin-path)
fi
APP="${1:-build}/Underduck.app"; TONE="$APP/Contents/Helpers/ToneSource.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$TONE/Contents/MacOS"
cp "$BIN/Underduck" "$APP/Contents/MacOS/"
mkdir -p "$APP/Contents/Frameworks"
ditto .build/ud-sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$APP/Contents/Frameworks/Sparkle.framework"
cp .build/ud-sparkle/LICENSE "$APP/Contents/Resources/Sparkle-LICENSE"
cp assets/Underduck.icns "$APP/Contents/Resources/"
cp "$BIN/ToneSource" "$TONE/Contents/MacOS/"
plist() { # path id name executable
  cat > "$1" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$2</string><key>CFBundleName</key><string>$3</string>
<key>CFBundleExecutable</key><string>$4</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string><key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.2</string><key>LSUIElement</key><true/><key>CFBundleIconFile</key><string>Underduck</string>
<key>NSAudioCaptureUsageDescription</key><string>Underduck changes the volume of each app. Nothing is recorded or saved.</string>
</dict></plist>
P
}
plist "$APP/Contents/Info.plist" app.underduck.Underduck "Underduck" Underduck
INFO="$APP/Contents/Info.plist"
plutil -insert SUFeedURL -string https://underduck.vercel.app/appcast.xml "$INFO"
plutil -insert SUPublicEDKey -string "$(cat site/update-key.txt)" "$INFO"
plutil -insert SURequireSignedFeed -bool YES "$INFO"
plutil -insert SURequireFeedBundleIdentifier -bool YES "$INFO"
plutil -insert SUSignedFeedFailureExpirationInterval -integer 0 "$INFO"
plutil -insert SUEnableAutomaticChecks -bool YES "$INFO"
plutil -insert SUAutomaticallyUpdate -bool NO "$INFO"
plutil -insert SUVerifyUpdateBeforeExtraction -bool YES "$INFO"
plutil -insert SUAllowsPackageUpdates -bool NO "$INFO"
plutil -insert SUAllowsKeyRotationBeforeExtraction -bool NO "$INFO"
plutil -insert SUEnableJavaScript -bool NO "$INFO"
plist "$TONE/Contents/Info.plist" app.underduck.Underduck.tone "Tone Source" ToneSource
# A fixed requirement keeps the audio permission across rebuilds. Never ship this: any app could claim the same identifier.
codesign -f -s - -r='designated => identifier "app.underduck.Underduck.tone"' "$TONE"
codesign -f -s - -r='designated => identifier "app.underduck.Underduck"' "$APP"
echo "Built $APP"
