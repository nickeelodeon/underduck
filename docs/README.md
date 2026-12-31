<img src="../assets/icon.svg" width="96" height="96" alt="">

# Underduck

Like the Windows volume mixer, but for your Mac. Give every app its own volume from the menu bar, and have your music get quieter when a call starts. Free, open source, and in beta.

**[Download 0.2.1](https://github.com/nickeelodeon/underduck/releases/download/v0.2.1/Underduck-0.2.1.zip)** · [Website](https://underduck.vercel.app) · [Help](https://underduck.vercel.app/help) · [Privacy](https://underduck.vercel.app/privacy) · [Updates](CHANGELOG.md)

<img src="../assets/underduck-on-mac.png" width="720" alt="Underduck's panel, with a volume level and live meter for Google Chrome at 60% and Spotify at 80%">

*Shown with sample apps and levels in the previous beta. The default is now an activity dot.*

## What it does
- **A volume for every app.** Drag along an app's row to turn it down, or click its icon to mute it.
- **Quieter music during calls.** Other apps drop when a call starts and return to your level when it ends. You choose how far they drop, and Restore brings them back early.
- **Levels that follow your headphones.** Underduck remembers each app's level separately for each output, such as AirPods and speakers.
- **Customizable mixer.** In Settings → Appearance, choose a theme, contrast, size and slider style. Keep the activity dot, switch to live meters or hide both.
- **Keyboard and VoiceOver.** Arrow keys change the level, Home and End jump to 0% and 100%, and Space or M mutes.

It only turns apps down. It can't make them louder than 100%, change bass and treble, or send apps to different speakers.

## Install
Needs macOS 14.2 or later. The build covers Apple silicon and Intel, but Intel has only been tried through Rosetta, not on a real Intel Mac.

1. [Download the zip](https://github.com/nickeelodeon/underduck/releases/download/v0.2.1/Underduck-0.2.1.zip), unzip it, and move Underduck to Applications.
2. Open it. macOS blocks it, because the app isn't signed with a paid Apple developer account and Apple hasn't checked it. Click **Done**.
3. Within an hour, go to **System Settings → Privacy & Security**, scroll to **Security**, and click **Open Anyway**.
4. Allow audio recording when asked. macOS requires it to change another app's volume. Nothing is saved or sent anywhere.

You'll need to repeat this after an update. If Underduck says it needs audio access although it's already on, turn it off and on again in
**Privacy & Security → Screen & System Audio Recording**.

Something not working? The [help page](https://underduck.vercel.app/help) covers common problems and questions.

Rather not trust a download? [Build it yourself](#build-and-test). Older versions are in [Releases](https://github.com/nickeelodeon/underduck/releases).

## Privacy
macOS calls it audio recording because Underduck has to receive an app's sound to play it back quieter. Your sound isn't saved or sent anywhere, and the app doesn't connect to the internet. macOS may show a recording dot while it works. [How Underduck handles your data](https://underduck.vercel.app/privacy)

## Known limits
- Early beta: call handling has only been tested with simulated calls, and the download has not been opened on a second Mac.
- Recorders that capture system audio still hear the original app as well as our copy (echo in Discord sharing/OBS).
- After a turned-down app has been quiet, its sound can start up to about 0.3 s late. Nothing is lost: playback cuts tiny repeating
  slices and blends across them until it is back in sync, usually in about a second. Not yet judged by ear.
- When capture and output sample rates differ (likely AirPods in call mode) it falls back to the slower combined
  device. Not yet tested on a real call.
- There are no automatic updates yet.
- Safari and FaceTime are matched by a small table of helper process names.

## How it works
- At 100%, macOS plays the app directly. While the mixer is visible, a temporary read-only tap measures its peaks. Below that, a Core Audio process tap mutes it and we play it back quieter. The meter reads the adjusted signal.
- Capture and playback are **separate devices** joined by a small ring buffer (`SplitDevice`). The usual single
  aggregate device added 205 ms on AirPods; this adds about 53 ms.
- On macOS 26+ apps with a saved level are tapped before they launch, so they never start at full volume.
- Capture stays armed but asleep (`kAudioAggregateDeviceTapAutoStartKey`), so an app's first sound is caught from its first sample.
- The output is released 5 s after an app goes quiet.
- If audio access is denied, macOS reports success but delivers silence, so the app tests access before touching anything.

## Build and test
- `scripts/build.sh` builds `build/Underduck.app` (command line tools are enough; macOS 14.2+)
- `scripts/release.sh` makes the public download in `build/release` (Apple silicon and Intel)
- `scripts/test.sh` runs the unit tests
- `build/Underduck.app/Contents/MacOS/Underduck --snapshot <folder>` draws every panel state, and writes what VoiceOver reads and what
  each key does to `voiceover.txt`
- `scripts/icon.sh` rebuilds the app icon after changing `assets/icon.svg`
- `scripts/probe.sh` measures the real audio path: level accuracy, glitches, delay, relaunch, calls, output switching, short sounds.
  Takes about two minutes. Add `latency`, `lifecycle`, `short`, `recover`, `call`, `restore`, `switch` or `start` to run one part. Uses quiet beeps.

## Website and updates
- `node site/build.mjs` builds the site into `site/dist` (open `site/dist/index.html`); `scripts/shots.sh` screenshots it
- `docs/CHANGELOG.md` is the record of every update. The site's updates page and the app's version number come from it.

## License
[MIT](../LICENSE). The website's font, Gabarito, is under the [SIL Open Font License](../site/src/fonts/OFL.txt).
