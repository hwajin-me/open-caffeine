# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## 1.8.7

- Automatic and manual update checks use the central distribution feed.

## [Unreleased]

## 1.8.12 - 2026-12-31

- In lid mode, Open Caffeine turns off the MacBook display when an external monitor is awake. A virtual screen alone cannot trigger this change.
- If macOS cannot restore the built-in display when you open the lid or unplug the monitor, Open Caffeine retries automatically.

## [1.8.11] - 2026-12-30

- Added 26 SwiftUI previews for the menu, settings, profiles, conditions and About panel.
- Isolated preview controls from live services and added layout and interaction tests for sample data.

## [1.8.10] - 2026-12-26

- Added Settings › Maintenance for helper repair and uninstall.
- Improved sleep, brightness and Screen Sharing recovery after crashes and interrupted removal.
- Reduced Universal Control polling and redundant iCloud settings writes.
- Preserved profile drafts when a profile changes on another Mac and kept feedback controls visible in smaller windows.

## [1.8.9] - 2026-12-26

### Added

- **Dim together with Universal Control** in Settings › Sessions & Battery, on by default. Linked Macs dim once all of them are idle, and using one lights the others. Each Mac needs this version. If a linked device can't be asked, such as an iPad, Universal Control's traffic decides.

### Fixed

- Linked Macs no longer keep each other's displays lit for as long as Universal Control is connected.

## [1.8.8] - 2026-12-26

### Changed

- While Universal Control links the Mac to another device, idle dimming doesn't darken the displays. Display Off and Dim Now still work.

## [1.8.6] - 2026-12-22

### Fixed

- Changes to screen saver prevention and display preferences take effect while a menu is open. If macOS rejects the change, the session keeps its previous sleep protection and retries with increasing delays.
- The menu and profile editor explain when screen saver prevention overrides the profile. Closed-lid rules still take precedence.
- While dimmed, a failed input monitor now falls back to system counters on the next poll so a key press can restore brightness.

## [1.8.5] - 2026-12-22

### Added

- Prevent automatic screen saver during sessions, even when the active profile allows display sleep. This option stays local to each Mac.

## [1.8.4] - 2026-12-21

### Fixed

- Ejecting the disk image Open Caffeine runs from, or running a download macOS opened
  from a hidden copy, no longer asks whether the app was deleted.

## [1.8.3] - 2026-12-21

### Added

- Settings › General › Maintenance: the lid helper's state with Reinstall Helper, and
  Remove Open Caffeine (moved there from Updates).
- Dragging the running app to the Trash asks whether to remove it completely (helper,
  login item, settings; sleep and Screen Sharing put back) or to put it back.

### Fixed

- Screen Sharing's relock is put back exactly as it was, including an explicit setting,
  also when the app is deleted, and removal keeps the helper until it is.

## [1.8.2] - 2026-12-21

### Fixed

- Leaving a Screen Sharing session no longer locks a Mac with "Don't lock with the lid
  closed" on. macOS locks the Mac again when the viewer leaves if it was locked when they
  connected; the helper now turns that off while the switch is on, and puts it back after.

## [1.8.1] - 2026-12-21

### Added

- An "External Monitor" profile condition, with is / is not: a profile can be used only
  while this Mac is on its own, or only at a desk with a monitor.
- "Don't lock with the lid closed" is set for each profile, next to "Stay awake with lid
  closed". It moved there from Sessions & Battery.

## [1.8.0] - 2026-12-21

### Added

- A Profiles tab in Settings. Profiles work without iCloud, and Automatic picks the first
  one whose conditions hold: Wi-Fi network, location, which Mac, battery or power
  adapter, a running process (Claude Code, Codex, agy, omp and other agents), a
  schedule, or a Focus that names the profile in its Open Caffeine filter.
- Each profile sets the default duration, keeping the display awake, dimming when idle
  (now in seconds, from 5 seconds to an hour) and staying awake with the lid closed.

### Changed

- Sync profiles from earlier versions are brought over: each Mac keeps its profile
  through a "Mac" condition. Profiles sync as one whole, with their conditions.
- The default duration, display and dimming settings moved from Sessions & Battery to
  Profiles. The battery threshold is now the same for every profile.

## [1.7.1] - 2026-12-21

### Fixed

- A failed battery reading can no longer crash the app or the lid helper.
- Turning on "Stay awake while logged out" reaches the lid helper at once, rather than
  up to 15 minutes later after earlier failures.
- Opened with the displays asleep, say after an update installed while nobody was
  there, a notification lights them only for a moment, and dimming waits. Dimming also
  waits when the app opens in a session switched away from.
- The battery slider's label follows the drag instead of catching up at the end.
- Deleting a sync profile that another Mac deletes meanwhile no longer shows an empty
  dialog. "Forget a Mac" shows each Mac's profile, to tell apart Macs with one name.

### Changed

- VoiceOver reads the time left on the menu-bar icon, and the result of sending
  feedback. The custom duration field is labelled "Minutes".
- Settings says that "Stay awake with lid closed" is switched on in the menu.
- Display Off and Dim Now say that they start a session if none is running.
- Less energy: the dimmer's timers get more slack, and the menu's progress ring
  animates briefly instead of all the time.

## [1.7.0] - 2026-12-21

### Added

- Sync profiles (Settings › General › iCloud, with sync on). Each Mac uses a profile:
  Shared, or one you make, say "Desk" for a Mac that stays shut and "Travel" for one
  you carry. The default duration, keeping the display awake, sleeping below a battery
  level and the dimming delay follow the profile; the look and the hot key stay the
  same on every Mac. A new profile starts with this Mac's settings, and switching
  applies at once, even offline. Macs are told apart by an ID made from their hardware,
  hashed, so a Mac set up again finds its profile. Deleting a profile sends its Macs
  back to Shared; "Forget a Mac" takes one you no longer use off the list. Once you
  use profiles, your other Macs see each Mac's name. Older versions keep working and
  see every Mac on Shared.

## [1.6.1] - 2026-12-20

### Fixed

- "Install updates automatically" also installs with the lid shut during a session. A
  MacBook always used that way would never have been updated.
- With the lid shut, replacing the lid helper after an update has 20 seconds instead of
  5 before the Mac may sleep.

## [1.6.0] - 2026-12-20

### Added

- "Stay awake while logged out" (Settings › Sessions & Battery, MacBooks, off by
  default, not synced). With "Stay awake with lid closed", the lid helper keeps the
  Mac awake by itself while nobody is logged in: at the login window, after a restart
  and during macOS setup or migration, when Open Caffeine can't run. It lets the Mac
  sleep below 20% battery or when it is too hot, and hands over to the app after a login.
  It can't work before a FileVault disk is unlocked, as macOS isn't running yet.
- "Install updates automatically" (Settings › Updates, off by default). Updates are
  downloaded without asking and installed once nobody has used the Mac for 2 minutes;
  a running session goes on. Not with the lid shut during a session. Once an update is
  downloaded, "Install and Reopen" installs it right away. Before, choosing automatic
  installs in the update window left them waiting until the app was quit.

## [1.5.12] - 2026-12-18

### Fixed

- Both monitors now regain their saved brightness when the second connects
  within three seconds and causes the first to go dark again.

## [1.5.11] - 2026-12-17

### Changed

- The new Liquid Glass app icon shows an open MacBook with a lit blue
  display. It adapts to light, dark, clear and tinted appearances.
  Your menu bar icon preference stays the same.

## [1.5.10] - 2026-12-17

### Changed

- Updated the release notes link and documented how to verify and restore
  the Homebrew app when another build has the same version number.
  App features are unchanged.

## [1.5.9] - 2026-12-16

### Added

- "Don't lock with the lid closed" (Settings › Duration › Display, MacBooks, off by
  default, not synced). With "Stay awake with lid closed", a shut lid with no other
  screen no longer turns the display off, which locked the Mac when System Settings
  asks for the password right away. The display stays on and goes dark (brightness 0)
  until the lid opens; it goes dark again shortly after a key lights it. Only while
  this user is at the console. Anyone who opens the lid can use the Mac.

## [1.5.8] - 2026-12-16

### Fixed

- "Stay awake with lid closed" works again right after an update. The helper of the
  version replaced was kept running to hold sleep across the relaunch, but with its
  code on disk replaced it failed the app's signature check: every request was refused
  until the Mac restarted. The app now has launchd replace that helper with its own.
- When the helper has to be registered again, a refusal right after removing the old
  one is retried, and at launch the helper is registered again if the switch is on but
  it went missing.

## [1.5.7] - 2026-12-16

### Fixed

- A session that ends while a dialog is open (Custom Duration) gives lid-close sleep
  back right away, not once the dialog closes. Heat and the lid switch apply at once too.
- The battery charge is read from the Mac's own battery even when a UPS is listed first,
  and rounded as the menu bar shows it (24.9% is 25%, not 24%). A nearly empty battery
  reads 1%, no longer 0% ("unknown"), so the battery limit still ends the session.

## [1.5.6] - 2026-12-16

### Added

- A "Sunrise" menu bar icon to match the app icon: a cup with the sun above it,
  outlined while idle, filled with rays when awake. The icon picker shows its nine
  styles in three columns.

## [1.5.5] - 2026-12-16

### Changed

- A cleaner app icon in the macOS Tahoe style: the cup, its handle and the sun are
  centred and larger, with a rounder cup, a slimmer handle, shorter rays and a brighter
  blue.

### Fixed

- "Stay awake with lid closed" no longer stops working without a word when launchd
  can't start the helper (its registration still pointing at an app copy that is gone,
  for instance after an app update): a request that gets no answer within 15 seconds
  counts as failed, the switch says lid-close sleep isn't blocked, the request is
  retried, and after two such failures the helper is registered again from this app.
  Before, the one request stayed on the wire for good and closing the lid slept the Mac.
- A reply still queued from a lost helper connection can no longer mark lid mode active.
- An update or crash relaunch no longer lights a Mac nobody has used for the last two
  minutes; the session keeps it awake either way and the first touch lights the screen.
- The battery limit ends a session even while a dialog is open.

## [1.5.4] - 2026-12-15

### Fixed

- Displays get back the brightness they had before the dimming, not 100%. The level is
  written down once when the dimming starts and kept until the displays are lit again,
  also when a monitor comes back during the dimming at full brightness, on another port
  (a new UUID), or while another app (BetterDisplay's brightness sync) fades it.
- Right after the dimming ends, a display that something else lights to full is set
  back to its level. A step of the brightness keys stays.
- A damaged brightness journal no longer leaves displays dark and turns down every
  dimming after it. It is set aside next to the journal, the dark displays get the
  levels from a backup of the last journal (or 60%), and dimming works again.

## [1.5.3] - 2026-12-15

### Fixed

- With "Dim displays when idle" off, a Dim Now ended by the Mac or its displays going
  to sleep (or the lid closing) also stops watching input, instead of keeping the input
  watch running until the next change.

### Changed

- Checking for input while the displays are dark no longer allocates memory ten times a
  second.
- The README explains why a screen being captured, also by an app in the background,
  can stay faintly visible: the black cover is removed then, and some panels (the LG
  UltraFine, for one) still show the picture at a backlight of 0.

## [1.5.2] - 2026-12-15

### Fixed

- Dimming lowers the backlight again when the brightness guard takes long to start, as
  it does the first time after an install or update: a claim left unanswered for 4
  seconds is made again 2 seconds later, up to 5 times, instead of leaving only the
  black cover over a lit screen. A guard that falls over while starting no longer uses
  up those tries twice.

## [1.5.1] - 2026-12-15

### Fixed

- A key pressed just as Input Monitoring is granted or revoked while the displays are
  dark lights them, instead of being missed.
- With "Ignore automation tools" on, the input watch runs only while dimming needs it,
  not on every mouse move all day, and checking its permission (about 6 ms each time)
  no longer blocks the app every 5 seconds.
- Lighting up checks the backlight half as often while it fades in.

## [1.5.0] - 2026-12-15

### Added

- "Dim Now" in the menu darkens every display right away, until you use your Mac. Unlike
  Display Off it doesn't lock the screen, so apps keep working, and it works whether or
  not "Dim displays when idle" is on.
- "Ignore automation tools" (Settings › Sessions & Battery): only your own mouse,
  trackpad and keyboard count as use, so displays dim and stay dark while apps or
  scripts control your Mac. Needs the Input Monitoring permission; without it everything counts as before.
- Notifications no longer light the screens during a session: when the displays are
  off and macOS wakes them without your input, they go back to sleep. Your input, the
  lid, a monitor plugged in or out, or waking them again within 10 seconds (the power
  button, Touch ID) keeps them on. Dim Now and dimming already hide notifications.

### Fixed

- Two identical monitors that come back under new IDs both get a brightness back; before,
  one could stay black. (If they had different levels, which one gets which can't be
  told apart.)
- A monitor replugged within a second while the displays are dark goes dark again, and
  one whose brightness can't be read at first is tried again instead of staying lit.
- Dimming no longer sets a display to 0 on the strength of a confirmation the brightness
  guard may have withdrawn meanwhile (a stalled app, a restarted guard, a recovery in
  flight), and the record of the levels is flushed to disk before any display goes dark.
- The brightness guard keeps its record when it is stopped during a dim, so the next
  start checks again; it stays registered once dimming is used, since macOS may leave an
  agent that is registered again disabled until it is allowed in Login Items.
- Input right after dimming, or during a slow check, always lights the displays.
- A session started when Open Caffeine opens wakes displays that are already asleep, so
  it no longer sits behind a dark, locked screen (for example after a crash and
  relaunch). It doesn't wake a screen under a shut lid.
- Display Off and Dim Now only act for the session they were chosen in, not one started
  in the second before they take effect.
- Granting or revoking Input Monitoring while the displays are dark no longer lights them.
- A brightness claim for a newly connected display that the guard refuses no longer ends
  the guard's watch over displays still getting their brightness back.
- The Login Items notice also shows when the brightness guard couldn't be registered.

## [1.4.2] - 2026-12-14

### Fixed

- Displays dimmed when idle now light up at full brightness in one step instead of
  appearing dim and then brightening, also when another app (such as BetterDisplay's
  brightness sync) fades a display back in.
- Dimming re-checks every display a moment later and turns down any that another app
  brought back up, so the backlight really goes off.

## [1.4.1] - 2026-12-14

### Changed

- Refreshed the app icon with a sunrise behind a white coffee cup. The menu panel,
  Settings, About, and update window now use the same artwork.

## [1.4.0] - 2026-12-14

### Added
- "Remove Open Caffeine…" (Settings › Updates) removes the app with its lid helper,
  login item and settings. Homebrew's uninstall now removes the helper and the login
  item too, and `--zap` everything; upgrades keep the helper's approval.
- A session goes on after an update is installed, also with the lid closed.
- "Dim displays when idle" (Settings › Sessions & Battery, off by default): during a
  session, all displays go dark after 1 to 30 minutes without input and light up
  again when you use the mouse, trackpad or keyboard. The displays stay on and your
  Mac stays awake. Their brightness comes back even if Open Caffeine is force-quit.
  While it is on, "Open Caffeine" is listed in System Settings › General › Login Items.
- Your Macs can share their settings through iCloud Drive: menu bar icon, hot key,
  appearance, default duration, countdown, keep the screen on, battery limit and how
  long to wait before dimming. Turn on "Sync settings with iCloud" in Settings >
  General on each Mac. Settings already in iCloud replace the ones on the Mac you
  turn it on for.

### Changed
- A new app icon, made for the current macOS: a white cup whose steam is the first
  light of morning. It follows the Dark, Clear and Tinted icon styles.
- A calmer menu panel on a single sheet of Liquid Glass. It says when a session
  ends, uses the accent color only for what is on, and stays readable over any
  wallpaper and with Reduce Transparency, Increase Contrast and Reduce Motion.

### Fixed
- With "Stay awake with lid closed", the built-in display no longer stays lit under the
  closed lid when a monitor is unplugged, something wakes the display, or the session
  starts with the lid already closed. Virtual displays no longer count as a monitor.
- Opening the lid lights up dimmed displays.
- Dimmed displays get their brightness back even if Open Caffeine and the process that
  guards them are killed together, or if Open Caffeine hangs.
- The lid switch no longer briefly shows an error when its helper restarts.
- If the app is deleted while it runs, your Mac can sleep normally again.

## [1.3.0] - 2026-12-14

### Added
- "+15 min" next to the countdown makes a running timed session longer.
- Open Caffeine can start a session when it opens, with your default duration.
  Turn it on in Settings.
- The menu panel works from the keyboard: Tab or the arrow keys move, Space or
  Return activates, Esc closes.
- A notification when a low battery ends your session. macOS asks for permission
  when you set a battery limit.
- A message when a session can't be started.

### Changed
- The battery limit now only applies on battery power, as Settings says; a session
  no longer ends while the Mac is charging.
- Starting a session with the battery already below the limit now ends it right
  away and says why, instead of at the next battery reading.

### Fixed
- A timed session that runs out while the Mac is asleep now ends when it wakes,
  and changing the date or time no longer shortens or extends a session. The menu
  bar countdown is right again straight away in both cases.
- The menu panel closes when you click in one of Open Caffeine's own windows or
  switch apps.
- The custom duration, lid mode and other messages open in front, ready for typing.
- Settings and About come back on screen after the display they were on is
  disconnected.
- Feedback can't be changed while it is being sent, so nothing is lost or mixed up.
- Choosing many screenshots no longer freezes Settings, files that aren't working
  images are skipped with a message, and names with quotes or line breaks no
  longer break the upload.
- The selected duration is readable with light accent colors, and the focus ring
  of switches follows their shape.
- With automatic update checks turned off, opening the app no longer risks one.
- If the lid helper's approval is withdrawn, the app no longer keeps trying to
  reach it, and a Mac with its lid closed goes to sleep without delay.
- Waiting for the lid helper's approval no longer wakes the app every 3 seconds
  for as long as it runs.

## [1.2.0] - 2026-12-14

### Added
- Menu bar icons that show whether your Mac is being kept awake: a MacBook whose
  screen fills in, outline coffee cups that fill up, and a dot. Solid cups now
  steam only during a session.
- Homebrew install: this repository is also a tap for the `open-caffeine` cask.

### Changed
- The MacBook is the new default icon. An icon you already picked is kept.
- Updates now come from hwajin-me/open-caffeine, signed with a new key. Coming
  from 1.1.0 or earlier, install this version by hand once.
- Redesigned Settings: an icon gallery, clearer groups and contrast, a sidebar
  that works with the arrow keys, and better VoiceOver labels.
- With "Stay awake with lid closed", a Mac whose session ends with the lid shut
  goes to sleep about 5 seconds later instead of at once.

### Fixed
- With the lid closed, an external display connected and the Mac on power,
  starting, stopping or switching a session no longer puts the Mac to sleep.
- Stopping a session and starting another within a few seconds no longer puts a
  Mac with its lid closed to sleep in between.
- Changing a running session's duration or display setting no longer leaves a
  moment in which the Mac isn't kept awake.
- Raising the low-battery limit above the current charge now ends a running
  session right away instead of at the next battery reading.
- The Beta update channel now takes effect, and "Last checked" stays up to date.
- The menu bar panel no longer runs off the edge of the screen.
- The custom duration window opens in front and accepts stray spaces.
- ⌘, no longer opens a second settings window.
- Switching tabs in Settings keeps unsent feedback.
- "Show instruction message when Open Caffeine opens" now does what it says.

## [1.1.0] - 2026-11-25

### Added
- "Display Off" button in the menu-bar panel. It turns the displays off right
  away while the Mac keeps running, and starts a session first if none is
  running (if the session ends in the meantime, the screen stays on).
- "Stay awake with lid closed" switch on MacBooks: while a session runs, closing
  the lid no longer puts the Mac to sleep. It needs a one-time approval of a small
  helper in System Settings, turns the built-in display off when the lid closes,
  and lets the Mac sleep below 20% battery or when it gets hot. Sleep comes back
  when the session ends or Open Caffeine quits or crashes (retried until it
  works, and restored after a helper crash too), and if that happens while the
  lid is closed, the Mac goes to sleep right away.

### Changed
- The panel's screen saver button is now a half-width "Screensaver" button next
  to "Display Off", so the panel keeps its height.
- With "Keep the screen on", Open Caffeine now also blocks system sleep
  directly, so the Mac stays awake even after the display is turned off by
  hand (Display Off, a hot corner, or a keyboard shortcut).
- Releases are signed with Developer ID and notarized by Apple, so macOS opens a
  downloaded copy without System Settings › Privacy & Security › Open Anyway.

### Fixed
- Release builds no longer include code-coverage instrumentation.

## [1.0.3] - 2026-11-12

### Added
- "Hide seconds in countdown" option (off by default) that shows the remaining
  time as hours:minutes in the menu bar and panel.

### Fixed
- The panel countdown no longer briefly shows more than the chosen duration
  right after a session starts.
- Entering a very large custom duration no longer crashes the app. Custom
  durations now take 1 to 10,080 minutes (7 days), and the prompt asks again
  when the value is out of range.
- Turning on "Show countdown" during a session no longer leaves the menu-bar
  countdown frozen.
- VoiceOver now names each settings switch and reads whether it is on or off,
  and the switches can be reached with the keyboard. The pop-up menus, the
  battery slider, the hot-key field, and the menu-bar icon choices are labeled
  too. In the menu-bar panel, the cup reads as a "Stay awake" switch and the
  duration buttons read as "5 min", "Forever", and so on.
- The menu-bar panel no longer runs a once-a-second timer while it is closed,
  so Open Caffeine stays idle in the background instead of waking every second.

## [1.0.0] - 2026-05-28

First public release.

### Added
- Menu-bar utility that keeps the Mac awake for a chosen duration (presets,
  Forever, and a custom duration).
- Countdown next to the menu-bar icon (toggleable).
- Three coffee glyph styles with Light / Dark / Auto appearance.
- Liquid Glass popover and a macOS Tahoe-style Preferences window.
- "Keep the screen on" toggle (prevents display sleep; on by default).
- Global hotkey, start-at-login, show-in-dock, default duration, and a
  battery-threshold auto-stop.
- Start screensaver action.
- Automatic updates via Sparkle, served from an EdDSA-signed appcast.

[Unreleased]: https://github.com/hwajin-me/open-caffeine/compare/80888b5...HEAD
[1.8.11]: https://github.com/hwajin-me/open-caffeine/compare/9243243...80888b5
[1.8.10]: https://github.com/hwajin-me/open-caffeine/compare/v1.8.9...9243243
[1.8.9]: https://github.com/hwajin-me/open-caffeine/compare/v1.8.8...v1.8.9
[1.8.8]: https://github.com/hwajin-me/open-caffeine/compare/v1.8.7...v1.8.8
[1.8.6]: https://github.com/hwajin-me/open-caffeine/compare/v1.8.5...v1.8.6
[1.8.5]: https://github.com/hwajin-me/open-caffeine/compare/v1.8.4...v1.8.5
[1.8.4]: https://github.com/hwajin-me/open-caffeine/compare/v1.8.3...v1.8.4
[1.8.3]: https://github.com/hwajin-me/open-caffeine/compare/v1.8.2...v1.8.3
[1.8.2]: https://github.com/hwajin-me/open-caffeine/compare/v1.8.1...v1.8.2
[1.8.1]: https://github.com/hwajin-me/open-caffeine/compare/v1.8.0...v1.8.1
[1.8.0]: https://github.com/hwajin-me/open-caffeine/compare/v1.7.1...v1.8.0
[1.7.1]: https://github.com/hwajin-me/open-caffeine/compare/v1.7.0...v1.7.1
[1.7.0]: https://github.com/hwajin-me/open-caffeine/compare/v1.6.1...v1.7.0
[1.6.1]: https://github.com/hwajin-me/open-caffeine/compare/v1.6.0...v1.6.1
[1.6.0]: https://github.com/hwajin-me/open-caffeine/compare/v1.5.12...v1.6.0
[1.5.12]: https://github.com/hwajin-me/open-caffeine/compare/v1.5.11...v1.5.12
[1.5.11]: https://github.com/hwajin-me/open-caffeine/compare/v1.5.10...v1.5.11
[1.5.10]: https://github.com/hwajin-me/open-caffeine/compare/v1.5.9...v1.5.10
[1.5.9]: https://github.com/hwajin-me/open-caffeine/compare/v1.5.8...v1.5.9
[1.5.8]: https://github.com/hwajin-me/open-caffeine/compare/v1.5.7...v1.5.8
[1.5.7]: https://github.com/hwajin-me/open-caffeine/compare/v1.5.6...v1.5.7
[1.5.6]: https://github.com/hwajin-me/open-caffeine/compare/v1.5.5...v1.5.6
[1.5.5]: https://github.com/hwajin-me/open-caffeine/compare/v1.5.4...v1.5.5
[1.5.4]: https://github.com/hwajin-me/open-caffeine/compare/v1.5.3...v1.5.4
[1.5.3]: https://github.com/hwajin-me/open-caffeine/compare/v1.5.2...v1.5.3
[1.5.2]: https://github.com/hwajin-me/open-caffeine/compare/v1.5.1...v1.5.2
[1.5.1]: https://github.com/hwajin-me/open-caffeine/compare/v1.5.0...v1.5.1
[1.5.0]: https://github.com/hwajin-me/open-caffeine/compare/v1.4.2...v1.5.0
[1.4.2]: https://github.com/hwajin-me/open-caffeine/compare/v1.4.1...v1.4.2
[1.4.1]: https://github.com/hwajin-me/open-caffeine/compare/v1.4.0...v1.4.1
[1.4.0]: https://github.com/hwajin-me/open-caffeine/compare/v1.3.0...v1.4.0
[1.3.0]: https://github.com/hwajin-me/open-caffeine/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/hwajin-me/open-caffeine/releases/tag/v1.2.0
[1.1.0]: https://github.com/sapsaldog/open-caffeine/compare/v1.0.3...v1.1.0
[1.0.3]: https://github.com/sapsaldog/open-caffeine/compare/v1.0.2...v1.0.3
[1.0.0]: https://github.com/sapsaldog/open-caffeine/releases/tag/v1.0.0
