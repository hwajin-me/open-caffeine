<img src="OpenCaffeine/Resources/Assets.xcassets/AppGlyph.imageset/app-glyph@2x.png" width="96" height="96" align="right" alt="Open silver MacBook with a glowing blue display">

# Open Caffeine

Open Caffeine is a macOS menu bar app that keeps your Mac awake during downloads, renders, and presentations. Choose a duration or keep it awake until you stop the session.

**Requires macOS 26 (Tahoe) or later** on Apple silicon or Intel.

## Install

**Homebrew**

```sh
brew tap hwajin-me/tap
brew trust --cask hwajin-me/tap/open-caffeine
brew install --cask hwajin-me/tap/open-caffeine
```

**Manual download**

Download the latest Open Caffeine ZIP from [GitHub Releases](https://github.com/hwajin-me/homebrew-tap/releases?q=open-caffeine-v), unzip it, and move **Open Caffeine.app** to **Applications**.

Open the app, click its menu bar icon, choose a duration under **Keep awake for**, then click the cup. Click it again to stop.

## Features

- Pick a preset from 5 minutes to 12 hours, set a custom timer up to 7 days, or run indefinitely.
- Check the countdown in the menu bar and add **+15 min** without restarting.
- Keep the display awake for a presentation, or use **Display Off** while a download continues.
- Use **Dim Now** to darken all displays without locking your Mac.
- Stop automatically when the battery drops below a level you choose.
- Keep a MacBook awake with the lid closed after approving the helper.
- Set a global shortcut, launch at login, and sync settings through iCloud Drive.

## Screenshots

<p align="center">
  <img src="github/assets/idle.png" width="42%" alt="Open Caffeine idle with duration presets and display controls">
  <img src="github/assets/timed.png" width="42%" alt="A running 15-minute session with a countdown and the +15 min button">
</p>

## Uninstall

**Homebrew** — Run `brew uninstall --cask open-caffeine` to keep your settings. Add `--zap` to remove local settings too.

**Manual install** — Choose **Settings › Maintenance › Remove Open Caffeine…**. This ends the session, removes background helpers and local settings, and moves the app to the Trash. Shared settings stay in iCloud Drive.

## License

[MIT](LICENSE) © Open Caffeine contributors.

## Related project

[Caffeine for Mac](https://intelliscapesolutions.com/apps/caffeine) was originally developed by Lighthead Software.
