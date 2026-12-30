# Underduck

Mac menu bar app for per-app volume, plus its website in `site/`. See `README.md` to build and test.

## Keep the changelog up to date
`CHANGELOG.md` is the single record of updates. The website's updates page is generated from it.

- Any change a person using the app or website would notice needs an entry under **Unreleased**, in the same commit.
- Follow the writing rules at the top of that file.
- To finish a version, rename **Unreleased** to `## x.y.z - YYYY-MM-DD` and add a new empty **Unreleased** above it.
  `scripts/build.sh` takes the app's version number from the newest finished version.
- Run `node site/build.mjs` afterwards. It stops with an error if the changelog is malformed.

## Claims on the website
Only state what has been measured or is in the app. Don't invent reviews, user numbers or prices. Don't say lowering
music during calls is unique, because other apps do it.

## Releases
The beta is free, open source (MIT) and not signed by Apple. The user approves every release before it goes public.

- `scripts/release.sh` makes the download. Never publish the output of `scripts/build.sh`: its signature is only safe on your own Mac.
- While the build isn't notarized, the website must keep the steps in `site/src/install.html` and say that Apple hasn't checked the app.
- Set `download` and `source` in `site/site.json` only once those links work for the public.
- Don't put personal details in commits, files or release notes.
