import AppKit
@testable import OpenCaffeine
import SwiftUI
import XCTest

@MainActor
final class SettingsLayoutTests: XCTestCase {
    func testRemovalIsNeverTheDefaultOrEscapeAction() {
        let prompts = [
            RemovalPrompt.confirmation(), TrashPrompt.confirmation(canPutBack: true),
            TrashPrompt.confirmation(canPutBack: false), RemovalPrompt.unavailableDisplaysAlert()
        ]
        XCTAssertEqual(prompts.map { $0.buttons.count }, [2, 3, 2, 2])
        XCTAssertTrue(prompts[3].informativeText.contains("stay dark"))
        XCTAssertTrue(prompts.prefix(3).allSatisfy { $0.informativeText.contains("iCloud") })
        for prompt in prompts {
            prompt.layout()
            XCTAssertFalse(prompt.buttons[0].hasDestructiveAction)
            XCTAssertEqual(prompt.buttons[0].keyEquivalent, "\u{1b}")
            XCTAssertTrue(prompt.buttons[1].hasDestructiveAction)
            XCTAssertEqual(prompt.buttons[1].keyEquivalent, "")
            XCTAssertFalse(prompt.window.defaultButtonCell === prompt.buttons[1].cell)
        }
    }

    func testImmediateFailureLeavesNoProgressPanelOpen() {
        let before = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
        XCTAssertEqual(RemovalPrompt.showProgress { .appStillRunning }, .appStillRunning)
        XCTAssertEqual(Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init)), before)
    }

    func testMenuPanelFitsWithAndWithoutAnActiveSession() throws {
        let store = TestDefaults(name: "\(TestDefaults.suiteName).\(UUID().uuidString)")
        defer { store.remove() }
        let session = CaffeineSession(assertion: MockSleepAssertion())
        let settings = AppSettings(defaults: store.defaults)
        let lid = LidSleepController(
            conditions: {
                LidSleepConditions(
                    enabled: true, sessionActive: session.state.isActive, helperApproved: false,
                    power: PowerStatus(onBattery: false, batteryPercent: 80), thermal: .nominal
                )
            },
            helperIsApproved: { false }, helper: MockSleepDisabler(), system: MockSystemSleeper(),
            closedLidShouldSleep: { false }, sleepDisabledNow: { false }, schedule: { _, _ in }
        )
        var idleSize: NSSize?
        for active in [false, true] {
            if active { try session.start(.minutes(60)) }
            lid.refresh()
            let panel = MenuPanelView(
                session: session, starter: SessionStarter(session: session, alert: MockUserAlerter()),
                settings: settings, clock: PanelClock(), focus: MenuPanelFocus(rows: { [] }),
                lidSleep: lid, hasLid: true
            )
            let view = NSHostingView(rootView: panel.background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.appearance = NSAppearance(named: active ? .aqua : .darkAqua)
            window.contentView = view
            view.setFrameSize(view.fittingSize)
            if let idleSize { XCTAssertEqual(view.fittingSize, idleSize) }
            idleSize = view.fittingSize
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(view.frame.width, Tokens.Panel.width, accuracy: 1)
            XCTAssertGreaterThan(view.frame.height, 0)
        }
        session.stop()
    }

    func testTabsFitTheSettingsWindow() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let mac = try SimulatedMac(UUID().uuidString, in: folder)
        defer {
            mac.store.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        mac.profiles.createProfile(named: String(repeating: "W", count: 40))
        for tab in SettingsTab.allCases {
            let content = SettingsWindowLayout(tab: .constant(tab)) {
                detail(tab, mac: mac)
            }
            let window = PreferencesWindowController.makeWindow(content: content)
            defer { window.close() }
            let view = try XCTUnwrap(window.contentView)
            for height in [SettingsWindowSize.minHeight, SettingsWindowSize.height] {
                window.appearance = NSAppearance(named: height == SettingsWindowSize.minHeight ? .aqua : .darkAqua)
                window.setContentSize(NSSize(width: SettingsWindowSize.width, height: height))
                view.layoutSubtreeIfNeeded()
                XCTAssertEqual(view.frame.width, SettingsWindowSize.width, accuracy: 1, tab.title)
                XCTAssertEqual(view.frame.height, height, accuracy: 1, tab.title)
            }
        }
    }

    @ViewBuilder private func detail(_ tab: SettingsTab, mac: SimulatedMac) -> some View {
        switch tab {
        case .general:
            GeneralSettingsView(
                settings: mac.settings, loginItem: LoginItemManager(service: FakeLoginItemService()),
                onDockVisibilityChange: { _ in }, isVisible: false, sync: mac.sync
            )
        case .maintenance:
            MaintenanceSettingsView(
                maintenance: MaintenanceActions(reinstallHelper: {}, helperState: { .installed }), isVisible: true
            )
        case .profiles:
            ProfilesSettingsView(engine: mac.profiles, sync: mac.sync, sources: .shared)
        case .appearance:
            AppearanceSettingsView(settings: mac.settings)
        case .sessions:
            DurationSettingsView(settings: mac.settings, tab: .constant(tab), isVisible: false)
        case .updates:
            UpdatesSettingsView(settings: mac.settings, updater: TestUpdater())
        case .feedback:
            FeedbackSettingsView(model: FeedbackViewModel(service: MockFeedbackService()))
        }
    }
}

@MainActor
private final class TestUpdater: SoftwareUpdating {
    var canCheckForUpdates = true
    var lastUpdateCheckDate: Date?
    var automaticallyChecksForUpdates = true
    var automaticallyInstallsUpdates = false
    var readyVersion: String? = "2.0"
    func checkForUpdates() {}
    func installReadyUpdate() {}
    func updateChannelDidChange() {}
}
