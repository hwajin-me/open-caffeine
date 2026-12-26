<img src="OpenCaffeine/Resources/Assets.xcassets/AppGlyph.imageset/app-glyph@2x.png" width="96" height="96" align="right" alt="Open silver MacBook with a glowing blue display">

# Open Caffeine

Keep your Mac awake while a download, render, or presentation runs. Start a timed
session from the menu bar or keep your Mac awake until you stop it.

**Requires macOS 26 (Tahoe) or later.** The universal app runs on Apple silicon and
Intel Macs that support Tahoe.

[Download the latest release](https://github.com/hwajin-me/homebrew-tap/releases?q=open-caffeine-v) · [Release notes](CHANGELOG.md)

<p align="center">
  <a href="https://www.producthunt.com/products/open-caffeine?utm_source=badge-featured&amp;utm_medium=badge&amp;utm_campaign=badge-open-caffeine" target="_blank">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://api.producthunt.com/widgets/embed-image/v1/featured.svg?post_id=1160317&amp;theme=dark" />
      <img src="https://api.producthunt.com/widgets/embed-image/v1/featured.svg?post_id=1160317&amp;theme=light" alt="Open Caffeine - Keep your Mac awake | Product Hunt" width="250" height="54" />
    </picture>
  </a>
</p>

<p align="center"><strong>🏆 Ranked #10 Product of the Day on Product Hunt</strong></p>

## Features

- Timed sessions from 5 minutes to 12 hours, custom lengths up to 7 days, plus a
  keep-awake-forever mode
- "+15 min" to make a running timed session longer
- Separate control over display sleep and system sleep
- Display Off: turn the screens off right away while the Mac keeps working
- Notifications don't light the screens: while a session runs and the displays are off, a wake that comes without your input puts them back to sleep
- Dim displays when idle (optional): darken every display when nobody uses the Mac, without putting them to sleep
- Dim Now: darken every display right away without locking the screen; the first touch of the mouse or keyboard brings them back
- Prevent automatic screen saver (optional) in **Settings › Sessions & Battery** keeps the display logically awake during sessions across profiles on this Mac. Use **Dim Now** for automation. **Display Off** and manual locking can still interrupt it. Ending the session restores the profile behavior.
- Dim together with Universal Control: while your Macs are linked, displays dim only when all of them are idle, and light up when you use one. Switch it off in **Settings › Sessions & Battery** (may need the Local Network permission). **Ignore automation tools** counts for a linked Mac only while that Mac runs a session with dimming on
- Ignore automation tools (optional): only your own mouse, trackpad and keyboard count as use, so the displays stay dark while apps or scripts control the Mac (needs Input Monitoring)
- Stay awake with the lid closed (MacBooks, optional): keep working with the lid shut, with automatic safety cutoffs
- Live menu-bar countdown and a customizable global shortcut
- Optional battery threshold that stops an active session on battery power and
  tells you with a notification
- A menu panel that works entirely from the keyboard
- Launch-at-login, an optional session at launch, Dock visibility, appearance, and menu-bar icon preferences
- Optional settings sync between your Macs through iCloud Drive
- EdDSA-verified automatic updates through Sparkle

## Install

With Homebrew (this repository is its own tap):

```bash
brew tap hwajin-me/tap
brew trust --cask hwajin-me/tap/open-caffeine
brew install --cask hwajin-me/tap/open-caffeine
```

To update an existing Homebrew installation, run:

```bash
brew upgrade --cask --greedy hwajin-me/tap/open-caffeine
```

If Homebrew reports that the app is current but the menu or settings look
different, check both the Homebrew receipt and the installed app:

```bash
brew list --cask --versions open-caffeine
plutil -extract CFBundleIdentifier raw "/Applications/Open Caffeine.app/Contents/Info.plist"
plutil -extract CFBundleShortVersionString raw "/Applications/Open Caffeine.app/Contents/Info.plist"
```

The direct download and Homebrew app use `com.opencaffeine.OpenCaffeine`.
If another app occupies that path, quit it and move it to a backup location.
A matching version number can cause Homebrew to skip an upgrade. To restore
the Homebrew app without deleting its preferences, run:

```bash
brew reinstall --cask hwajin-me/tap/open-caffeine
```

Reopen **Open Caffeine** from Applications and repeat the checks above.

For a manual install, download the ZIP from [GitHub Releases](https://github.com/hwajin-me/homebrew-tap/releases?q=open-caffeine-v),
extract it, and move **Open Caffeine.app** to `/Applications`. The app is signed
with Developer ID and notarized by Apple. To update it, choose **Settings › Updates › Check Now**.

## Start a session

Open the menu bar panel and click the cup to start or stop a session. Choose a
duration under **Keep awake for**. During a timed session, click **+15 min** to extend it.

| What you want | What to do |
| --- | --- |
| Let a task run while the display sleeps normally | Turn off **Keep display awake**. |
| Keep a presentation visible | Turn on **Keep display awake** and turn off **Dim displays when idle**. |
| Darken the screens without disconnecting them | Turn on **Dim displays when idle**. Choose a delay in **Settings › Sessions & Battery**. Move the mouse or press a key to restore brightness. |
| Darken the screens now, while an automation keeps running | Click **Dim Now** in the menu, and turn on **Ignore automation tools** in **Settings › Sessions & Battery** so that input from the automation doesn't light them. |
| Work with a MacBook closed | Turn on **Stay awake with lid closed** and follow the helper approval prompt. Review the [lid safety limits](#how-lid-mode-works). |
| Stay awake at the login window, too | With lid mode on, turn on **Stay awake while logged out** in **Settings › Sessions & Battery**. |
| Get updates without being asked | Turn on **Install updates automatically** in **Settings › Updates**. They install while you're away. |
| Share preferences across Macs | Turn on **Sync settings with iCloud** in **Settings › General** on each Mac. [Existing iCloud settings take precedence](#how-settings-sync-works). |

## Uninstall

- **In the app:** Settings › Maintenance › **Remove Open Caffeine…** ends the session, makes
  sure your Mac can sleep again, removes the lid helper, the brightness agent, the login
  item and all settings on this Mac, and moves the app to the Trash. Settings shared
  through iCloud stay in iCloud Drive › Open Caffeine, since your other Macs use them;
  delete that folder yourself once no Mac needs it.
- **If removal stops:** Wake or reconnect any dimmed displays and try again. If you no
  longer have a display, **Remove Anyway** in the app discards its saved brightness
  level. That display may stay dark. If the lid
  helper needs attention, open **Settings › Maintenance** to allow or reinstall it.
  Open Caffeine keeps your local settings while brightness, sleep, or system item
  cleanup is pending. A session ended by removal stays stopped.
- **Homebrew:** `brew uninstall --cask open-caffeine` removes the app, the lid helper,
  the brightness agent and the login item and keeps your settings; add `--zap` to remove those too. Upgrading and
  reinstalling keep everything, including the helper's approval. (Requires 1.4.0 or later.)
- **Dragging the app to the Trash** leaves your settings, and possibly an entry in System
  Settings › General › Login Items that does nothing without the app. Your Mac can sleep
  normally: the helper puts sleep back when the app quits, or when it finds it deleted.

## Build from source

Prerequisites:

```bash
brew install xcodegen swiftlint
```

Generate and build:

```bash
xcodegen generate
xcodebuild -project OpenCaffeine.xcodeproj -scheme OpenCaffeine -configuration Release build
```

The app bundle is in `~/Library/Developer/Xcode/DerivedData/OpenCaffeine-*/Build/Products/Release/Open Caffeine.app`.

## Releasing updates (Sparkle)

Auto-updates use [Sparkle](https://sparkle-project.org). `SUFeedURL` points at
`appcast.xml` in this repo (served via `raw.githubusercontent.com`), and updates
are EdDSA-signed with the private key in your login keychain, account `open-caffeine` (public key is in
`Info.plist` as `SUPublicEDKey`).

To cut a release:

1. Bump `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml`.
2. Run `Scripts/release.sh` — builds Release, signs it with Developer ID, has
   Apple notarize it, zips, EdDSA-signs, and regenerates `appcast.xml` and the Homebrew cask. It needs a
   "Developer ID Application" certificate of the team and notarytool credentials
   saved as `open-caffeine`; the top of the script shows how to set up both.
3. Commit the version bump, `CHANGELOG.md`, and `appcast.xml` as `Release v<version>`,
   tag that commit `v<version>`, push the tag, and create the GitHub release from it
   with `dist/Open-Caffeine-<version>.zip` attached.
4. Push `main`: the committed `appcast.xml` is what `SUFeedURL` serves.

The **Updates** settings tab ("Check Now", automatic checks and automatic installs) drives the real
Sparkle updater against that feed.

## Run tests

```bash
xcodebuild -project OpenCaffeine.xcodeproj -scheme OpenCaffeine -destination 'platform=macOS' test
```

## Coverage

Every **logic** file must keep **100% line coverage**. The gate runs the suite with
coverage and fails if any non-excluded file under `OpenCaffeine/` or `Shared/` drops below 100%:

```bash
Scripts/coverage-gate.sh
```

GitHub Actions runs the gate on pull requests and pushes to `main`. To run it locally before each push, enable the hook once per clone:

```bash
git config core.hooksPath Scripts/hooks
```

Bypass a single push with `git push --no-verify`.

**What's excluded and why.** Only UI/AppKit/system *shells* are exempt — SwiftUI view
bodies, the `@main` entry, `AppDelegate`/`MenuBarController` wiring, `NSAlert`/`NSWindow`
presenters, and thin IOKit/SMAppService/KeyboardShortcuts/NSWorkspace adapters. Their
decision logic has been extracted into separately-tested types (`GeneralSettingsActions`,
`BatteryThresholdFormatter`, `MenuBarIconModel`, `CustomDurationParser`, `AppLaunchLogic`,
`BatterySnapshotParser`, the `*Providing`/`*Controlling` seams). The full, justified list
lives in `Scripts/coverage_check.py` — new source files are **not** exempt by default, so
adding one forces a conscious choice: test it, or extract its logic and list the shell.

## Manual QA Checklist

- [ ] Start for 5 min → countdown begins at 5:00 next to icon.
- [ ] After 5 min, icon reverts and sleep works again.
- [ ] Forever → still awake after 30 min idle.
- [ ] Forever + "Keep display awake" ON (default) → screen stays on past the display-sleep timer.
- [ ] "Keep display awake" OFF → display may sleep, but the Mac stays awake.
- [ ] Toggling "Keep display awake" during an active session takes effect immediately.
- [ ] Hotkey toggles caffeine on/off.
- [ ] Start-at-login toggle survives reboot.
- [ ] Show-in-dock toggle takes effect immediately.
- [ ] Battery threshold triggers stop (use `pmset` if hard to drain).
- [ ] `pmset -g assertions` shows both `PreventUserIdleDisplaySleep` and `PreventUserIdleSystemSleep` while active (only `…SystemSleep` when "Keep display awake" is off).
- [ ] About menu shows custom Open Caffeine panel.
- [ ] Screensaver button launches the screen saver.
- [ ] Desktop Mac (no lid) → no "Stay awake with lid closed" switch in the panel.
- [ ] MacBook: turning on "Stay awake with lid closed" explains itself once, then opens System Settings to allow the helper; after allowing, the caption disappears.
- [ ] MacBook, session running, lid mode on → `pmset -g | grep SleepDisabled` shows `1`; closing the lid keeps the work running and the built-in display dark. Stopping the session (or turning the switch off) → `0`.
- [ ] MacBook, lid mode active → force-quit Open Caffeine → `SleepDisabled` goes back to `0` within seconds.
- [ ] MacBook on battery below 20% → caption says it's paused and `SleepDisabled` is `0`; plugging in brings it back.
- [ ] MacBook, lid mode on, 5-minute session, lid closed (no external display) → when the session ends the Mac goes to sleep (`pmset -g log | grep -i " Sleep "`).
- [ ] Display Off → panel closes, the displays turn off about a second later, and the Mac stays awake (the countdown keeps running). When idle, it first starts a session with the selected duration.
- [ ] Display Off, then a notification arrives → the displays light for a moment and go back to sleep; a key press, the lid or plugging in a monitor keeps them on.
- [ ] Dim Now → panel closes, every display goes dark about a second later without locking, and the first mouse or key input lights them at their earlier brightness.
- [ ] Dim displays when idle, 1 minute, session running → all displays go dark after a minute without input and light up at the first mouse movement or key, at the brightness they had. `pmset -g assertions` shows "Open Caffeine keeping dimmed displays on" while dark.
- [ ] The same with "Keep display awake" off, over a full-screen app, and with a timed session that ends while dark (the displays light up).
- [ ] While dark: `killall -9 "Open Caffeine"` → the displays light up at once. Kill only `OpenCaffeineBrightnessGuard` → they stay dark and it runs again. `killall -9 "Open Caffeine" OpenCaffeineBrightnessGuard` → they light up after about three seconds.
- [ ] While dark: `killall -STOP "Open Caffeine"` → after ten seconds the brightness is back behind the black windows; `killall -CONT` → input lights everything up. Turn Open Caffeine off in Login Items › Allow in the Background → Settings says displays only turn black, and they do.
- [ ] While dark: unplug a display and plug it back in, and (MacBook) open and close the lid → after the next input every display has its brightness back.
- [ ] While dark: open the lid → the displays light up.
- [ ] MacBook, lid mode on, session running, lid shut, only a monitor in use: unplug it → the built-in display is off (no light at the edges) and the Mac keeps running; plug it in → it lights up.
- [ ] Install an update during a session with the lid shut → the Mac stays awake and the session goes on with the right time left.
- [ ] Settings › Maintenance › Remove Open Caffeine… → app in the Trash, no entry in Login Items, `pmset -g | grep SleepDisabled` is 0 or missing.
- [ ] `brew upgrade`/`brew reinstall` keep the lid helper's approval; `brew uninstall` removes it; `--zap` also removes the settings.
- [ ] While dark: press a brightness key → the displays light up and aren't left nearly black.
- [ ] Custom duration prompt accepts minutes input.
- [ ] Switching Appearance in Settings changes the menubar icon immediately.
- [ ] Two Macs with "Sync settings with iCloud" on → a change on one (icon, hot key, battery limit) shows up on the other without a relaunch, and the new hot key works there.
- [ ] Deleting the "Open Caffeine" folder in iCloud Drive while sync is on → it comes back and no setting changes.
- [ ] Refusing access to iCloud Drive, or turning iCloud Drive off → the line under the switch says so and the app keeps working.

## Project layout

```
OpenCaffeine/
  App/                 # @main, AppDelegate (bootstrap)
  MenuBar/             # NSStatusItem controller, menu builder, countdown formatter, custom-duration prompt
  Services/            # SleepAssertion, CaffeineSession, DisplayOffAction, DisplayDimmer, BrightnessDimmer, LidSleepController, HotKeyService, BatteryMonitor, LoginItemManager, ScreenSaverLauncher
  Settings/            # SwiftUI settings window and sidebar
  Sync/                # Settings sync through iCloud Drive: file format, merge rules, file access
  Models/              # CaffeineDuration, SessionState, MenuBarIconStyle, LidSleepState
  Resources/           # Assets.xcassets, About panel
OpenCaffeineHelper/    # Root helper for lid mode (runs `pmset -a disablesleep`) + its launchd plist
OpenCaffeineBrightnessGuard/  # launchd agent that gives darkened displays their brightness back if the app dies, + its plist
Shared/                # XPC protocol + trust rules shared by the app and the helper
  Brightness/          # Shared brightness journal, recovery logic, and DisplayServices access
OpenCaffeineTests/      # XCTest suites + Mocks/
docs/superpowers/      # Spec + plan that drove this build
project.yml            # XcodeGen project definition (single source of truth — .xcodeproj is regenerated, not committed)
.swiftlint.yml         # Lint config (file_length 500 hard cap)
```

## How settings sync works

Off by default; turn on "Sync settings with iCloud" in Settings › General on each Mac.
The settings are kept in one readable file in your own iCloud Drive:
`Open Caffeine/Settings.json`
(`~/Library/Mobile Documents/com~apple~CloudDocs/Open Caffeine/Settings.json`).
Until sync is on, Open Caffeine doesn't touch iCloud Drive. macOS may ask for
permission the first time.

| Synced | Stays on each Mac |
| --- | --- |
| Menu bar icon, appearance, hot key | Start at login, start a session at launch |
| Default duration, keep the screen on | Show icon in Dock, instruction message |
| Show countdown, hide its seconds | Stay awake with the lid closed |
| Battery limit | Update settings, the sync switch itself |

- **Turning it on.** For each setting, a value already in iCloud replaces the one on
  this Mac. Settings that aren't in iCloud yet are added from this Mac, if you changed
  them from the default. Turning sync off leaves the settings and the file as they are;
  turning it on again works like the first time.
- **Changes on two Macs.** Settings are merged one by one, so changes to different
  settings are both kept. For the same setting, the later change wins. A change made
  after a Mac has seen another Mac's change always counts as later, even if its clock
  is behind. Only two changes made without seeing each other are compared by clock.
- **The file.** Each setting has its value, the time it changed, and a random ID of
  the installation that changed it. There is nothing else about you or your Mac in it.
  If you delete it, it is made again from what your Macs remember; turn sync off on all
  of them first to get rid of it. A damaged file is replaced by the next Mac that has
  settings to write, and a value that makes no sense is ignored. A file that would grow
  past 256 KB isn't written; Settings says so.
- **Hot key.** If macOS on one Mac uses the combination for something else, that Mac
  keeps its own hot key and Settings says so. A clash with another app can't be detected.
- **Battery limit.** A limit that came from another Mac applies without asking for
  permission to show notifications.
- **Versions.** Settings added by a newer version are kept in the file by older ones.

A change made just before quitting is written the next time Open Caffeine opens.

To sync another setting, add a row to `SyncedSetting.all` in
`OpenCaffeine/Sync/SyncedSetting.swift`. Its check must refuse every value the
Settings window can't produce.

iCloud key-value storage would need a provisioning profile for this bundle identifier,
which the project doesn't have. A plain file needs no entitlement.

## How lid mode works

macOS sleeps a MacBook when its lid closes no matter which power assertions an
app holds, so "Stay awake with lid closed" needs `pmset -a disablesleep`, which
only root can set. Open Caffeine ships a small helper for that:

- It is registered with `SMAppService.daemon` and only runs after you allow it in
  System Settings › General › Login Items & Extensions.
- It can run exactly two commands: `/usr/bin/pmset -a disablesleep 1|0`, and
  `/usr/bin/pmset sleepnow` about 5 seconds after sleep comes back while the lid is shut.
- It only accepts connections from Open Caffeine signed by the same team.
- A change only counts once both the saved setting (`pmset -g`) and the kernel
  (IOPMrootDomain's `SleepDisabled`) show it: `pmset` can print an error and
  still exit 0, and the two are applied separately.
- Sleep is one system-wide setting: it stays disabled while any Open Caffeine
  connection holds it and comes back when the last one lets go — asks, quits,
  crashes, or is force-quit. A restore that fails is retried until it works.
- With "Stay awake while logged out" the helper keeps running and holds sleep itself
  while no user has a login session, under the same battery and heat limits. It remembers
  who turned that on in `/Library/Application Support/Open Caffeine/awake-logged-out`.
- Before disabling sleep it writes a marker file, removed only once sleep is
  confirmed back. If the helper itself dies, launchd restarts it (`KeepAlive`)
  and the restart puts sleep back; the same happens at boot. If launchd stops the
  helper (unregistered, shutdown), it refuses new requests and retries putting
  sleep back, exiting with an error if it can't (so launchd tries again).
- If the helper goes away, the app asks a new one for the hold when it still wants
  it, warns while the kernel says sleep is still disabled, and — if it keeps
  running with the lid shut (approval revoked) — puts the Mac to sleep itself.
- macOS decides about sleep at the moment the lid closes. So whenever lid mode
  ends while the lid is still shut (session over, low battery, heat, quit, or
  crash), the Mac is put to sleep after about 5 seconds — unless macOS keeps it awake for an
  external display on power (closed-display mode).
- The app only asks for it while a session is running and the switch is on, and
  lets the Mac sleep below 20% battery (on battery power) or when macOS reports
  serious heat.
- While it keeps the Mac running with the lid shut and no other screen in use, the
  built-in display is turned off and not kept on: when the lid closes, when a monitor is
  unplugged later, and when something wakes it (less and less often if that keeps
  happening). A monitor or an AirPlay screen counts as in use. Other virtual displays
  don't: a Sidecar iPad can't be told apart from one that exists only in software.
- When Sparkle installs an update during a session, the session goes on in the new
  version. Sleep is not held off in between; with the lid shut the helper just waits a
  minute for the new version instead of 5 seconds before it puts the Mac to sleep.
- If the app is deleted while the helper runs, it puts sleep back and exits. It removes
  its marker file's folder whenever sleep is back.

The helper needs a team-signed build. Releases are signed with Developer ID, so
lid mode works in them; it is not part of the Mac App Store version (sandboxed
apps may not request root). Build your own team-signed copies with the hardened
runtime and without `get-task-allow`, so other code can't borrow the app's
identity to talk to the helper:

```bash
xcodebuild … -configuration Release \
  CODE_SIGN_IDENTITY="<your signing identity>" DEVELOPMENT_TEAM=<team> CODE_SIGN_STYLE=Manual \
  ENABLE_HARDENED_RUNTIME=YES CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build
```

Ad-hoc builds can't use the hardened runtime: library validation then refuses the
embedded `Sparkle.framework`, which has no team ID either.

## How dimming works

"Dim displays when idle" makes the displays dark, not asleep: to macOS they stay on,
so windows stay put and nothing disconnects. While they are dark, Open Caffeine holds
its own display assertion, even with "Keep display awake" off.

- **Built-in, Apple and LG UltraFine displays:** the hardware brightness goes to 0
  through the private DisplayServices framework, the one the brightness keys use.
- **Every display:** an opaque black window covers the screen, above the menu bar and
  full-screen apps; clicks go through it. On other monitors this is all that happens,
  so their backlight stays on, and the pointer stays visible. DDC/CI is left out on
  purpose: levels can't be read back reliably, and a monitor stuck at black has no
  brightness key to rescue it. The cover can't appear over the lock screen.
- **Idle** means no input from a mouse, trackpad or keyboard connected to the Mac,
  read from counters that need no permission. Input sent by other apps or over screen
  sharing doesn't light the displays; it, or a screen recording, only removes the
  black windows, so nobody elsewhere looks at a black screen. Any app that captures
  the screen counts, also in the background. The backlight stays at 0 then, which on
  some panels (the LG UltraFine, for one) still leaves the picture faintly visible.
- **Videos and presentations** get no exception. Pick a longer delay or turn it off.
- A display connected while dark goes dark too, since monitors also reconnect by
  themselves.
- The displays also light up when you open the lid, when the session ends, before the
  Mac or its displays go to sleep, and when you switch to another user.

Hardware brightness stays as it is when a process dies. So Open Caffeine never lowers it
on its own. `OpenCaffeineBrightnessGuard`, a launchd agent without special rights that is
registered while the setting is on, first has to write the levels to
`~/Library/Application Support/com.opencaffeine.OpenCaffeine/dimmed-displays.json` and
confirm. While the displays are dark, Open Caffeine reports to it every two seconds:

- If Open Caffeine quits, crashes or is killed, the agent restores the levels at once; if
  it hangs, after ten seconds.
- If the agent is killed, launchd starts it again and Open Caffeine, which noticed,
  reports anew. If both are killed, the new agent restores the levels after about three
  seconds. If the agent can't be reached, Open Caffeine lights the displays up itself.
- Without the agent, for example because you turned Open Caffeine off in System Settings ›
  General › Login Items, only the black windows are used. Settings says so then.
- A level is checked after it is restored, retried for about a minute, and then again when
  displays change, at login and at the next launch. A display unplugged while dark gets
  its level when it is plugged in again and Open Caffeine is running.

What this can't cover: if the Mac loses power while the displays are dark, they stay dark
until you log in (the brightness keys work). And the black windows of a hung app stay until
it recovers or is force-quit; only the brightness behind them is back. The agent runs only
while displays are dark or being restored, and for two seconds at login.

Other apps may change the brightness too. Each display is set when it goes dark and, if
another app brings it back up within half a second (BetterDisplay's brightness sync),
once more; after that it is left alone until it is restored. If by then it has a level of at least 20%, or as
bright as before, someone chose that and it stays; anything darker gets the original
back. Gamma tables, which BetterDisplay and f.lux use, are never touched.

## Architecture

See [`docs/superpowers/specs/2026-05-28-open-caffeine-design.md`](docs/superpowers/specs/2026-05-28-open-caffeine-design.md).

## License

[MIT](LICENSE) © Open Caffeine contributors.

Published downloads, Homebrew versions and release notes are managed in the [central distribution repository](https://github.com/hwajin-me/homebrew-tap).
