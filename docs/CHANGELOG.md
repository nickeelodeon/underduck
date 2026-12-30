# Changelog

Every change people would notice, newest first. The website's updates page is built from this file.

How to write an entry:

- Put new work under **Unreleased**. When a version is finished, rename that heading to the version and date.
- Group it as **Added**, **Changed** or **Fixed**.
- Say what is different for the person using the app, in one or two plain sentences. No code names or commit messages.
- Leave out anything not actually in the app.

## Unreleased

### Added
- A website, with a demo you can play with and this page of updates.

### Changed
- The website’s home page now uses pictures to show how calls, sound delay and saved levels work.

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
