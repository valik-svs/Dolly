# Dolly

<img src="docs/icon.png" width="128" alt="Dolly icon: a sheep with a clone ear tag">

A macOS app that creates standalone shortcut apps for other apps, files and commands:
its own Dock icon, name and Bundle ID, separate data, custom arguments and environment variables.

<img src="docs/demo.gif" width="800" alt="Demo: pick Firefox, name the clone Firefox Work, make the icon blue, write WORK on the tag, create the clone">

| | |
|---|---|
| <img src="docs/screen-tag.png" alt="Tag shapes: ear tag, circle, pentagon, rectangle, triangle, with corner, rounding, size and rotation sliders"> | <img src="docs/screen-palette.png" alt="Colour wheel with brightness and a hex code for the icon colour"> |
| Tag with any text, shape and colours | Any icon colour from the palette |
| <img src="docs/screen-clones.png" alt="List of clones in the dark theme"> | <img src="docs/screen-settings.png" alt="Settings: language, background check, automatic updates"> |
| All clones in one list, light and dark theme | Languages and automatic updates |

## Install

1. Download `Dolly-<version>.dmg` from [Releases](https://github.com/valik-svs/Dolly/releases/latest).
2. Open it and drag **Dolly** into **Applications**.
3. Dolly is not notarized by Apple, so macOS blocks the first launch. Open it once, then go to
   **System Settings → Privacy & Security** and click **Open Anyway**. Or run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Dolly.app
   ```

Requires macOS 14 or later. The app is universal (Apple silicon and Intel).

## Use

Pick an app (or drop an app, file or script on the window), check the name and icon, press **Create Clone**.
The app calls shortcuts "clones". Interface languages: English, Russian, Chinese, Japanese, Portuguese, Spanish.

- **Icon colour** repaints the whole icon: ready-made colours or a palette with a hex code.
- **Tag**: a 🐑 ear tag by default, numbered for the next clones of the same app. Change its text, colours and
  shape (ear, corners, rounding, size, rotation) and drag it on the preview. Clear the text to remove it.
- Edits to a finished clone wait until you press **Update Clone**.
- Launch options, data folder and other technical settings are under **Advanced**.

## Build

```bash
scripts/build-app.sh            # universal release build -> dist/Dolly.app
scripts/build-dmg.sh            # dist/Dolly-<version>.dmg (VERSION=1.2.3 to override)
scripts/build-icon.sh           # re-render Resources/AppIcon.icns from scripts/make-icon.swift
xcrun swift test                # unit tests
```

Always use `xcrun swift`: a swiftly toolchain earlier in `PATH` does not match the Xcode SDK.

CLI mode (for scripts and tests): `Dolly.app/Contents/MacOS/Dolly --build spec.json` builds a shortcut
from a `ShortcutSpec` JSON file and prints its path. It overwrites an existing Dolly shortcut with the same name.
With `DOLLY_NO_ALERT=1` a shortcut reports launch errors to stderr only.

## Shortcut types

| Type | How it works |
|---|---|
| App, Dock mode | The shortcut mirrors the target bundle. `DollyLauncher` becomes the main executable and `exec()`s the target binary through a symlink inside the shortcut, so the process's main bundle is the shortcut: it gets the shortcut's Info.plist (Bundle ID, name, icon) and its own Dock tile. |
| App, System mode | The launcher asks LaunchServices to open the original app with arguments and environment variables. The Dock shows the original app's icon. |
| File / folder | The launcher opens the file in its default app or a chosen one. |
| Command | The launcher `exec()`s an executable or script with arguments, environment variables and a working directory. |

### Mirror strategies (Dock mode)

- **Symlinks** to the original app. The shortcut always runs the installed version. Used for native apps.
- **APFS clone**: an unmodified copy-on-write clone of the app lives in `Contents/Dolly/<App>.app` and the
  mirror symlinks point into it. This is required for Chromium and Electron apps: their GPU and network helper
  processes run in a sandbox that can only read the shortcut's own bundle. The clone keeps the original
  Info.plist, so the code signature stays valid. The launcher re-clones it when the original's Info.plist
  changes, for example after an update. The clone takes no extra space when it is on the same volume as the app.

Links into the clone are relative, so a shortcut can be moved.

### Data separation

- `--user-data-dir=<path>` for Chromium and Electron apps (detected automatically).
- `-no-remote -profile <path>` for Firefox.
- Other apps share their data with the original by default. A `HOME` / `CFFIXED_USER_HOME` override can be
  chosen by hand; it hides the login keychain, so the app may be unable to save passwords or stay signed in.
- In Dock mode, a changed Bundle ID also separates preferences (UserDefaults).

### Updates

- **Original updated.** On its next start a shortcut follows the new version: it refreshes the APFS clone or the
  links, the executable name and the version number.
- **Background check** (off until you turn it on). A LaunchAgent, `~/Library/LaunchAgents/app.dolly.Dolly.watcher.plist`,
  runs `Dolly --watch` at login and once an hour; nothing stays in memory between the runs. It offers to update outdated
  shortcuts, or updates closed ones silently if **Update clones automatically** is on. Turn it off in Settings before
  deleting Dolly, or remove that file.
- **Dolly itself.** It looks for a new GitHub release when it opens and once a day in the background. The image is
  installed only if its SHA-256 matches the one GitHub reports, and the version, bundle ID and signature check out.
  This needs public releases: the GitHub API does not show those of a private repository.

### Permissions

macOS ties permissions such as Accessibility and Screen Recording to the code signature of the shortcut's launcher.
Dolly signs it ad hoc under a fixed name (`app.dolly.clone.<id>`) so that they are meant to survive rebuilds.
Shortcuts built by Dolly 0.1.0 need one rebuild, after which the permissions have to be granted once more.
Without a certificate the name does not prove who made the file: a program that can overwrite the launcher
can also inherit its permissions.

## Known limitations

- Apple system apps (`/System/Applications`) are protected by launch constraints and only work in System mode.
- Sandboxed App Store apps keep their data in a container tied to their signature, so their data cannot be separated.
- Shortcuts for apps that update themselves (Sparkle) have automatic updates turned off in their Info.plist.
  Electron's Squirrel updater may still try to update the shortcut.
- Not implemented yet: animated Dock icon effects, a menu bar icon for the shortcut, automatic data wipe on quit.

## Layout

```
Sources/DollyShared    LauncherConfig (JSON in each shortcut), BundleMirror (symlinks and clone)
Sources/DollyLauncher  main executable of every shortcut
Sources/DollyCore      ShortcutSpec, ShortcutBuilder, AppInspector, IconRenderer (tint, tag, .icns writer), IconTag (tag shapes), Parsers
Sources/Dolly          SwiftUI app: clone list, app picker, editor
Resources/Localizations  translations, keyed by the Russian text; Resources/changelog.json: what is new, in every language
scripts/build-app.sh   assembles and ad-hoc signs dist/Dolly.app
scripts/build-dmg.sh   packs it into a DMG with an Applications link
scripts/make-icon.swift draws the app icon (a sheep with a "clone" ear tag), build-icon.sh packs it into .icns
```

## Releases

Add the version to `Resources/changelog.json` and `Resources/Info.plist`, then push a tag `vX.Y.Z`: the Release workflow builds `Dolly-X.Y.Z.dmg` and attaches it to a GitHub release.

## License

Dolly is free software, licensed under the [GNU General Public License v3.0](LICENSE).
You may use, study, share and modify it; modified versions you distribute must stay under GPL-3.0
with their source available.
