# Changelog

Every change people would notice, newest first. The website's updates page is built from this file.

How to write an entry:

- Put new work under **Unreleased**. When a version is finished, rename that heading to the version and date.
- Group it as **Added**, **Changed** or **Fixed**.
- Say what is different for the person using the app, in one or two plain sentences. No code names or commit messages.
- Leave out anything not actually in the app.

## Unreleased

## 0.4.1 - 2027-01-01

Set exact volumes, hide apps and choose what gets muted when headphones disconnect.

### Added
- Click a percentage or Muted to type a volume from 0 to 100. Press Return to apply it and unmute, or Escape to cancel.
- Hold Shift before dragging an app’s slider to adjust the volume in 1% steps.
- Reset All Volumes in Settings lets you unmute every app and set it to 100% on the current output after confirmation.
- Right-click an app to hide it without changing its volume. Bring it back in Settings under Hidden Apps.
- In Settings under Headphone Protection, choose apps to mute if headphones disconnect and your Mac switches to its built-in speakers. You may hear a brief sound before the mute takes effect.

## 0.4.0 - 2027-01-01

Keep favorite apps close and listen to one at a time.

### Added
- Pin an app to the top of the mixer, even when it’s closed. Right-click its row to pin or unpin it.
- Right-click a playing app and choose Solo to hear it on its own. End Solo brings the other apps back. Solo ends automatically when the app stops playing or Underduck detects a call.
- Double-click an app’s slider to reset it to 100% and unmute it.
- Turn on Option-Command-U in Settings to open or close the mixer from another app.

### Fixed
- When you switch calls, Underduck can now follow the new call while the previous app is still playing sound after releasing the microphone.

## 0.3.0 - 2027-01-01

A simpler mixer, in any color you like.

### Added
- Sliders take their color from each app’s icon. In Settings, under Appearance, you can also pick one of ten colors or mix your own.
- A short welcome explains why your Mac asks about audio access the first time you open Underduck.

### Changed
- Sliders are slimmer, with the app’s name and exact level above them. You can still drag anywhere on the row.
- Apps that aren’t playing are smaller and gray, so the ones you can hear stand out.
- Settings is now the gear at the top of the mixer, and Quit is at the bottom of Settings.
- Audio meters start hidden. Turn them on in Settings, under Appearance.
- Slim replaces the Traditional slider. If you prefer the larger bars, choose Filled under Appearance.
- If you never changed the old blue, Filled slider or activity dot, you’ll get the new look. Your other appearance choices stay.

## 0.2.5 - 2026-12-31

A calmer, roomier mixer.

### Changed
- Apps in the mixer have more space between them, and the panel says only once that nothing is playing.
- Filled sliders no longer have a bright line along the bottom. High contrast keeps it.
- The first app no longer looks selected when you open the panel. The blue outline appears once you use the keyboard.

## 0.2.4 - 2026-12-31

Change volume with a scroll, and choose which apps calls leave alone.

### Added
- Scroll over an app to change its volume, or over the duck in the menu bar to change your Mac’s volume.
- Choose apps that stay at their normal volume during calls. Find them in Settings, under Lower other apps during calls.

## 0.2.3 - 2026-12-31

Get future updates right from the menu bar.

### Added
- Underduck checks for updates automatically. In Settings, check now, turn off automatic checks or choose to install signed updates when you quit.
- If you use 0.2.2 or earlier, you’ll need to replace the app in Applications once more to get the updater. Your saved levels stay in place.

## 0.2.2 - 2026-12-31

### Added
- In Settings → Appearance, preview themes, backgrounds, accent colors, slider styles and panel sizes. Reset restores the default look without changing your audio settings.
- Choose a simple activity dot, colorful or monochrome meters, or just the volume percentage.

### Changed
- Help explains the activity dot and how to adjust contrast. The Privacy page describes where appearance preferences are saved.
- Blue volume fills, clearer borders and darker labels make the mixer easier to read against a bright desktop. High contrast and the Mac’s Reduce Transparency setting give the panel a solid background.

## 0.2.1 - 2026-12-31

### Added
- Live meters beside each playing app show its audio level as you adjust the volume or take a call.
- The homepage shows how Underduck lowers volume in Swift, with links to the source code, MIT license, releases and issue tracker.
- A new Privacy page explains how Underduck handles sound, detects calls and remembers settings, plus what the website saves in your browser.
- A lost duck now points you home or to Help when a website link leads to a missing page.
- Help highlights search matches and opens matching answers. Jump straight to common fixes or copy a link to a specific answer.
- Follow illustrated installation steps on the homepage and in Help, from moving Underduck into Applications to adjusting your first app.
- Tap the homepage duck to make it dive. It wears headphones when you play sound in the demo.
- The website follows your device’s appearance. Choose Light or Dark in the navigation bar to save a different preference.
- A website, with a demo you can play with and this page of updates.
- Control the panel from the keyboard: arrow keys change the level, Home and End jump to 0% and 100%, and Space or M mutes.
- A help page on the website, with install steps, fixes for common problems and answers to questions.

### Changed
- You can now open Privacy from the top navigation on every page.
- Waves roll past the duck, clouds drift across the daytime sky, and stars twinkle at night. Switching themes fades between the two scenes in supported browsers. Pause the scenery in the footer or use Reduce Motion on your device.
- Switch between Light, System and Dark directly in the navigation bar.
- Try the mixer and find installation instructions at the top of the homepage. The navigation stays in view as you scroll, and every page now links to support topics in the footer.
- Updates now separates upcoming changes from released versions in a timeline.
- In Help, press Command-K or Control-K to search. Use the clear button to see all topics again.
- Search Help, jump to a topic or expand a single answer. Installation now has a numbered walkthrough.
- The website’s navigation now pairs each link with an icon and highlights the current page on Help and Updates.
- The website’s home page now uses pictures to show how calls, sound delay and saved levels work.
- VoiceOver now reads each app’s level, whether it’s muted, and how far a call has lowered it.
- Clearer messages when audio access is off, no speakers are connected, Mac audio isn’t responding, or an output can’t be used.
- The website works better with keyboards and VoiceOver, and links to it now show a picture.

### Fixed
- Underduck could crash if your headphones disconnected at the wrong moment.
- If sound gets stuck, Underduck now notices within a few seconds, plays the app normally, and then tries again. Before, the app could stay silent.
- After a brief audio problem, Underduck goes back to your chosen level by itself.
- Calls are noticed reliably when two call apps are open at once.
- When headphones start late after silence, sound gets back in step with video in about a second. It used to take around 20 seconds.
- Underduck no longer uses battery to animate its panel while the panel is closed.
- With two copies of Underduck open, one could turn down its own sound.

## 0.2.0 - 2026-12-31

The app gets its name, its duck and a proper panel.

### Added
- A free download that anyone can use, for both Apple silicon and Intel Macs.
- The source code is open to everyone under the MIT license.
- The name Underduck, a duck icon, and a small duck for the menu bar.
- A new panel. Drag anywhere along an app's row to set its volume, or click its icon to mute it.
- Switch between AirPods, speakers and other outputs from the panel.
- During a call, each row shows how loud the app is now and marks the level it will return to.
- A Restore button that brings your other apps back up without leaving the call.
- A settings page, with an option to open Underduck when you log in.

### Changed
- Apps that are playing are listed first. Quiet ones move below.

## 0.1.1 - 2026-12-31

### Fixed
- Short sounds, such as notifications, could lose their first half second when an app had been quiet. Now they play from the very start.

### Changed
- If your headphones are slow to wake up, Underduck holds the sound and catches up, so nothing is skipped.

## 0.1.0 - 2026-12-31

The first working version.

### Added
- A separate volume and mute for every app.
- Other apps get quieter when you join a call and come back when you leave.
- Levels are remembered for each app on each output, so your headphones and speakers can differ.
- On macOS 26 and later, an app you've turned down starts at that level the moment it opens.
