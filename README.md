# Open Caffeine

Keep your Mac awake from the menu bar. Pick a duration and click the cup to start or stop.

<p>
  <img src=".github/assets/idle.png" width="310" alt="Open Caffeine menu with timer presets, display actions, and lid controls">
  <img src=".github/assets/timed.png" width="310" alt="An active session showing time remaining and the +15 min button">
</p>

## Install

Requires macOS 26 or later on Apple silicon or Intel.

```sh
brew tap hwajin-me/tap
brew trust --cask hwajin-me/tap/open-caffeine
brew install --cask hwajin-me/tap/open-caffeine
```

For a manual install, download the ZIP from [GitHub Releases](https://github.com/hwajin-me/homebrew-tap/releases?q=open-caffeine-v) and move **Open Caffeine.app** to **Applications**.

## Features

### Timers and display controls

Choose a preset, enter a custom duration up to seven days, or stay awake indefinitely. Use **+15 min** to extend a running timer. **Dim Now** and **Display Off** let a session continue with a dark screen. Keeping a MacBook awake with the lid closed requires helper approval.

### Sessions & Battery

Set a battery cutoff, prevent the automatic screen saver during a session, or dim linked Macs together over Universal Control.

<img src=".github/assets/sessions-battery.png" width="720" alt="Sessions & Battery settings for display behavior and low-battery protection">

### Profiles

Save different timer, display, and lid settings. Switch profiles manually or match rules such as a Wi-Fi network, a connected display, or a time of day.

<img src=".github/assets/profiles.png" width="720" alt="Profiles settings showing saved profiles and their priority">

<img src=".github/assets/profile-rules.png" width="560" alt="Profile editor showing session settings and rules for Wi-Fi and an external display">

### General

Set a global shortcut, launch at login, or share settings through iCloud Drive.

<img src=".github/assets/general.png" width="720" alt="General settings showing the keyboard shortcut, startup options, and iCloud sync">

### Appearance

Choose a menu bar icon and decide whether the countdown appears beside it.

<img src=".github/assets/appearance.png" width="720" alt="Appearance settings with menu bar icon choices and countdown controls">

<details>
<summary>Updates, maintenance, and feedback</summary>

**Updates** controls automatic checks and downloads.

<img src=".github/assets/updates.png" width="720" alt="Updates settings showing automatic checks and a ready-to-install update">

**Maintenance** shows helper status and lets you remove a manually installed copy of the app. For Homebrew, run `brew uninstall --cask open-caffeine`. Add `--zap` to remove local settings too.

<img src=".github/assets/maintenance.png" width="720" alt="Maintenance settings showing helper status and the Remove Open Caffeine button">

**Feedback** accepts comments and screenshot attachments.

<img src=".github/assets/feedback.png" width="720" alt="Feedback form showing a sample rating and comment with an option to attach screenshots">

</details>

## Credits

Based on [sapsaldog/open-caffeine](https://github.com/sapsaldog/open-caffeine). Released under the [MIT License](LICENSE).
