#!/usr/bin/env python3
"""100% line-coverage gate for Open Caffeine's own logic files.

Reads `xcrun xccov view --report --json` output on stdin and fails (exit 1) if any
non-excluded source file under OpenCaffeine/ or Shared/ (code shared with the
root helper) is below 100% line coverage.

EXCLUDE holds UI / AppKit / system-shell files whose decision logic has been
extracted into separately-tested types. Keep the list tight and justified — every
entry is code we consciously chose not to unit-test. New source files are NOT
exempt by default: add tests, or extract the logic and list the shell here.
See README "Coverage" for the rationale.
"""
import json
import os
import sys

EXCLUDE = {
    # @main entry + composition root: lifecycle wiring, no extractable logic left.
    "OpenCaffeine/App/OpenCaffeineApp.swift",
    "OpenCaffeine/App/AppDelegate.swift",
    # AppKit menu-bar orchestration: NSStatusItem, NSPopover, Combine observers.
    "OpenCaffeine/MenuBar/MenuBarController.swift",
    # SwiftUI Liquid Glass popover body: declarative view, logic in models.
    "OpenCaffeine/MenuBar/MenuPanelView.swift",
    "OpenCaffeine/MenuBar/MenuPanelComponents.swift",
    # Borderless transparent panel host (NSPanel + event monitors) for the popover.
    # Logic: MenuPanelFocus, MenuPanelInput (tested).
    "OpenCaffeine/MenuBar/MenuPanelController.swift",
    # NSAlert modal presenter: runModal() blocks the test runner.
    "OpenCaffeine/MenuBar/CustomDurationPrompt.swift",
    "OpenCaffeine/MenuBar/LidModePrompt.swift",
    # Activates the app and shows a window or NSAlert in front. Logic: WindowPlacement.
    "OpenCaffeine/App/FrontPresenter.swift",
    # Standard AppKit "About" panel presentation.
    "OpenCaffeine/Resources/AboutPanel.swift",
    # Declarative design tokens (fonts, radii) — no logic.
    "OpenCaffeine/Resources/Theme.swift",
    # SwiftUI view bodies: declarative; logic lives in *Actions / *Formatter / *Model.
    "OpenCaffeine/Settings/PreferencesScene.swift",
    "OpenCaffeine/Settings/GeneralSettingsView.swift",
    "OpenCaffeine/Settings/ProfilesSettingsView.swift",
    "OpenCaffeine/Settings/ProfileEditorView.swift",
    "OpenCaffeine/Settings/ConditionEditor.swift",
    # Wi-Fi, CoreLocation, libproc and the Focus filter: system boundaries. What they
    # read is judged by ProfileMatcher, which is tested.
    "OpenCaffeine/Profiles/SystemConditionSources.swift",
    "OpenCaffeine/Profiles/ProfileFocusFilter.swift",
    "OpenCaffeine/Settings/AppearanceSettingsView.swift",
    "OpenCaffeine/Settings/DurationSettingsView.swift",
    "OpenCaffeine/Settings/UpdatesSettingsView.swift",
    "OpenCaffeine/Settings/MenuBarIconPicker.swift",
    "OpenCaffeine/Settings/SettingsComponents.swift",
    "OpenCaffeine/Settings/PreferencesWindowController.swift",
    # Canvas-drawn rating faces (declarative view shell).
    "OpenCaffeine/Settings/RatingFace.swift",
    "OpenCaffeine/Settings/FeedbackSettingsView.swift",
    # Thin OS-API shims: IOKit / SMAppService / KeyboardShortcuts / NSWorkspace /
    # NSAlert / UserNotifications.
    "OpenCaffeine/Services/SystemAdapters.swift",
    "Shared/SystemBatteryProvider.swift",
    "OpenCaffeine/Services/ScreenSaverLauncher.swift",
    # Idle dimming shells: wiring of notifications, event counters, black windows, the
    # SMAppService agent, and the DisplayServices framework. Logic: DisplayDimmer,
    # BrightnessDimmer, BrightnessAgent*, BrightnessRestor*, BrightnessJournal (tested).
    "OpenCaffeine/App/DisplayDimming.swift",
    "OpenCaffeine/Services/DisplayDimmingAdapters.swift",
    # Universal Control's sockets and the datagrams between linked Macs. Logic:
    # LinkedUseMonitor.
    "OpenCaffeine/Services/UniversalControlLink.swift",
    "Shared/Brightness/DisplayServicesBrightness.swift",
    # Lid mode shells: SMAppService + NSXPCConnection to the root helper, and IOKit
    # clamshell notifications + CoreGraphics display list. Logic: LidSleepController.
    "OpenCaffeine/Services/LidSleepHelperClient.swift",
    "OpenCaffeine/Services/LidMonitor.swift",
    # Removal shell: SMAppService, running copies, defaults, alerts. Logic: AppRemoval,
    # RemovalFiles, CommandLineMode (tested).
    "OpenCaffeine/App/SystemRemoval.swift",
    # Shared with the root helper: the XPC protocol + Security code-signing lookups,
    # and the IOKit reads (root domain, framebuffers, power source). The lid decision
    # lives in Clamshell, the helper's rules in SleepHelperCore and PMSetSleepControl
    # (tested).
    "Shared/LidSleepHelperProtocol.swift",
    "Shared/PeerTrust.swift",
    "Shared/ClamshellReader.swift",
    "Shared/RootDomain.swift",
    "Shared/LoginSessions.swift",
    # Settings sync shell: NSFileCoordinator, NSFilePresenter and NSFileVersion. Logic:
    # SettingsFile, SyncDocument, SyncState and SettingsSync (tested).
    "OpenCaffeine/Sync/CoordinatedSettingsFile.swift",
    # Sparkle updater wrapper (SPUStandardUpdaterController).
    "OpenCaffeine/Services/UpdaterService.swift",
    # Usero feedback URLSession orchestration over tested transport builders/parsers.
    "OpenCaffeine/Services/FeedbackService.swift",
}


def main():
    repo = os.environ.get("REPO", os.getcwd())
    src_prefixes = tuple(os.path.join(repo, folder) + os.sep for folder in ("OpenCaffeine", "Shared"))
    report = json.load(sys.stdin)

    failures = []
    excluded_seen = set()
    checked = 0
    for target in report.get("targets", []):
        for entry in target.get("files", []):
            path = entry["path"]
            if not path.startswith(src_prefixes):
                continue  # third-party SPM sources, test target, etc.
            rel = os.path.relpath(path, repo)
            if rel in EXCLUDE:
                excluded_seen.add(rel)
                continue
            checked += 1
            covered, total = entry["coveredLines"], entry["executableLines"]
            if covered != total:
                failures.append((rel, covered, total))

    print(f"Coverage gate: {checked} logic file(s) checked, {len(excluded_seen)} excluded.")

    stale = EXCLUDE - excluded_seen
    if stale:
        print("\n⚠️  EXCLUDE entries that matched no file (rename/remove them):")
        for rel in sorted(stale):
            print(f"      {rel}")

    if failures:
        print("\n❌ Below 100% line coverage:")
        for rel, covered, total in sorted(failures):
            pct = (covered / total * 100) if total else 100.0
            print(f"      {rel}: {pct:.1f}% ({covered}/{total})")
        print("\nAdd tests to reach 100%, or — if this is genuinely UI/system glue —")
        print("extract its logic into a tested type and add the shell to EXCLUDE.")
        sys.exit(1)

    print("✅ All logic files at 100% line coverage.")


if __name__ == "__main__":
    main()
