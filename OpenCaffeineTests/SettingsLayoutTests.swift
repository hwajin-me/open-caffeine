import AppKit
@testable import OpenCaffeine
import SwiftUI
import XCTest

@MainActor
final class SettingsLayoutTests: XCTestCase {
    #if DEBUG
    func testCanvasServicesStayLocal() async {
        let empty = SettingsSamples(populated: false)
        XCTAssertEqual(empty.maintenance.helperState(), .failed)
        empty.maintenance.reinstallHelper?()
        XCTAssertEqual(empty.maintenance.helperState(), .installed)
        empty.showDock(true)
        XCTAssertTrue(empty.dockVisible)

        let samples = SettingsSamples()
        XCTAssertFalse(samples.dockVisible)
        samples.settings.syncWithICloud = true
        samples.sync.start()
        samples.sync.settingsDidChange()
        samples.settings.syncWithICloud = false
        samples.sync.settingsDidChange()
        XCTAssertTrue(samples.login.sync(enabled: true))
        XCTAssertTrue(samples.login.sync(enabled: false))
        samples.updater.updateChannelDidChange()
        samples.updater.checkForUpdates()
        XCTAssertNotNil(samples.updater.lastUpdateCheckDate)
        samples.updater.installReadyUpdate()
        XCTAssertNil(samples.updater.readyVersion)

        let file = SampleFile()
        file.start(onChange: { XCTFail("Unexpected change") }, onAccountChange: { XCTFail("Unexpected account") })
        var received: SyncDocument?
        file.exchange(SyncDocument()) { received = try? $0.get() }
        XCTAssertEqual(received, SyncDocument())
        file.stop()

        let feedback = samples.feedback
        await feedback.attachScreenshots(from: [URL(fileURLWithPath: "/sample.png")])
        XCTAssertTrue(feedback.draft.screenshots.isEmpty)
        let image = PendingScreenshot(data: Data([1]), fileName: "sample.png", mimeType: "image/png")
        feedback.addScreenshots([image])
        await feedback.send()
        guard case .failed = feedback.phase else { return XCTFail("Preview must reject uploads") }
        feedback.removeScreenshot(image.id)
        await feedback.send()
        XCTAssertEqual(feedback.phase, .success)
    }

    func testCanvasPresetsRenderInIsolation() {
        for window in [true, false] {
            let canvas = NSHostingView(rootView: SettingsCanvas(.general, window: window))
            XCTAssertEqual(canvas.fittingSize.width, window ? SettingsWindowSize.width : 510, accuracy: 1)
        }
        let empty = SettingsSamples(populated: false)
        let filled = SettingsSamples()
        XCTAssertTrue(empty.engine.library.profiles.isEmpty)
        XCTAssertEqual(filled.engine.library.profiles.count, 3)
        XCTAssertEqual(filled.profile.conditions.count, ProfileRuleKind.allCases.count)
        XCTAssertEqual(filled.sources.currentNetwork(), "Studio")
        for samples in [empty, filled] {
            let window = NSHostingView(rootView: PreferencesScene(samples: samples))
            XCTAssertGreaterThan(window.fittingSize.width, 0)
            let editor = ProfileEditorView(target: .profile(samples.profile), engine: samples.engine,
                                           sync: samples.sync, sources: samples.sources) {}
            XCTAssertGreaterThan(NSHostingView(rootView: editor).fittingSize.height, 0)
            for tab in SettingsTab.allCases {
                let view = NSHostingView(rootView: samples.detail(.constant(tab)).frame(width: 510, height: 620))
                XCTAssertEqual(view.fittingSize.width, 510, accuracy: 1)
                view.layoutSubtreeIfNeeded()
            }
        }
        for duration in [nil, CaffeineDuration.minutes(45), .forever] {
            let panel = NSHostingView(rootView: PanelCanvas(duration, hasLid: duration != .forever))
            XCTAssertGreaterThan(panel.fittingSize.height, 0)
        }
    }
    #endif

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
