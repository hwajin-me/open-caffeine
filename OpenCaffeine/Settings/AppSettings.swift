import Combine
import Foundation
import SwiftUI

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    /// Raw values are the `UserDefaults` keys. Never rename one.
    fileprivate enum Key: String, CaseIterable {
        case iconStyle
        case startAtLogin
        case startSessionAtLaunch
        case showIconInDock
        case showInstructionMessage
        case showCountdown
        case hideCountdownSeconds
        case keepDisplayAwake
        case stayAwakeWithLidClosed
        case appearanceMode
        case autoCheckUpdates
        case updateChannel
        case defaultDurationSeconds
        case sleepBelowBatteryPercent
        case dimDisplaysWhenIdle
        case dimDelayMinutes
        case preventScreenSaver
        case ignoreAutomationInput
        case dimWithLinkedDevices
        case syncWithICloud
        case keepUnlockedWithLidClosed
        case stayAwakeLoggedOut
        case syncProfile
        case dimDelaySeconds
        case profileLibrary
        case profileSelection
    }

    static let syncProfileKey = Key.syncProfile.rawValue
    static let profileLibraryKey = Key.profileLibrary.rawValue

    // Default values live in `init`, where the backing store is chosen.
    @AppStorage var iconStyleRaw: String
    @AppStorage var startAtLogin: Bool
    /// When true, opening the app starts a session of the default duration.
    @AppStorage var startSessionAtLaunch: Bool
    @AppStorage var showIconInDock: Bool
    @AppStorage var showInstructionMessage: Bool
    @AppStorage var showCountdown: Bool
    /// When true, countdowns render as `h:mm` without the seconds field.
    @AppStorage var hideCountdownSeconds: Bool
    /// When true, also prevents the display from sleeping (the screen stays on).
    @AppStorage var keepDisplayAwake: Bool
    /// MacBooks: keep working with the lid closed while a session runs (needs the helper).
    @AppStorage var stayAwakeWithLidClosed: Bool
    /// Under a shut lid the display is darkened rather than turned off, so the Mac
    /// doesn't lock. Set by the profile in use, so it syncs only inside profiles.
    @AppStorage var keepUnlockedWithLidClosed: Bool
    /// MacBooks, with `stayAwakeWithLidClosed`: the helper also keeps the Mac awake while
    /// nobody is logged in. Not synced: it changes what a Mac does with nobody there.
    @AppStorage var stayAwakeLoggedOut: Bool
    /// App appearance override: "auto" (default), "light", or "dark".
    @AppStorage var appearanceModeRaw: String
    /// Software-update preferences, applied by `UpdaterService`.
    @AppStorage var autoCheckUpdates: Bool
    @AppStorage var updateChannelRaw: String
    /// `-1` means Forever. Other values are seconds.
    @AppStorage var defaultDurationSeconds: Int
    /// On battery power, a session ends below this charge. `0` means disabled.
    @AppStorage var sleepBelowBatteryPercent: Int
    /// During a session, darkens every display once nobody has used the Mac for `dimDelay`.
    @AppStorage var dimDisplaysWhenIdle: Bool
    /// What versions before 1.8 used; `dimDelaySeconds` replaces it once set.
    @AppStorage var dimDelayMinutes: Int
    /// `0` until set: `dimDelayMinutes` then counts.
    @AppStorage var dimDelaySeconds: Int
    /// Local to this Mac. loginwindow checks the display assertion before starting the idle saver.
    @AppStorage var preventScreenSaver: Bool
    var requiresAwakeDisplay: Bool { keepDisplayAwake || preventScreenSaver }

    /// Only the user's own mouse, trackpad and keyboard count as use when dimming, not
    /// input that automation tools post. Needs the Input Monitoring permission.
    @AppStorage var ignoreAutomationInput: Bool
    /// Displays dim only once the devices linked by Universal Control are idle too.
    @AppStorage var dimWithLinkedDevices: Bool
    /// Share some settings with the user's other Macs (see `SyncedSetting.all`).
    @AppStorage var syncWithICloud: Bool
    /// The sync profile this Mac used before 1.8 (`SyncProfiles`); "" is Shared. No longer
    /// used: profiles now pick a Mac by a "Mac" condition. Kept so the key isn't reused.
    @AppStorage var syncProfile: String
    /// Every profile, as `ProfileLibrary.text`. Empty until a profile is made or changed.
    @AppStorage var profileLibrary: String
    /// How this Mac picks its profile (`ProfileSelection.raw`). Not synced.
    @AppStorage var profileSelection: String

    private var defaultsObserver: AnyCancellable?

    /// Settings live in `defaults`. The app uses `.standard`; tests pass a
    /// throwaway suite so they never touch the real preferences.
    init(defaults store: UserDefaults = .standard) {
        _iconStyleRaw = AppStorage(wrappedValue: MenuBarIconStyle.defaultStyle.rawValue, Key.iconStyle, store: store)
        _startAtLogin = AppStorage(wrappedValue: false, Key.startAtLogin, store: store)
        _startSessionAtLaunch = AppStorage(wrappedValue: false, Key.startSessionAtLaunch, store: store)
        _showIconInDock = AppStorage(wrappedValue: false, Key.showIconInDock, store: store)
        _showInstructionMessage = AppStorage(wrappedValue: false, Key.showInstructionMessage, store: store)
        _showCountdown = AppStorage(wrappedValue: true, Key.showCountdown, store: store)
        _hideCountdownSeconds = AppStorage(wrappedValue: false, Key.hideCountdownSeconds, store: store)
        _keepDisplayAwake = AppStorage(wrappedValue: true, Key.keepDisplayAwake, store: store)
        _stayAwakeWithLidClosed = AppStorage(wrappedValue: false, Key.stayAwakeWithLidClosed, store: store)
        _keepUnlockedWithLidClosed = AppStorage(
            wrappedValue: false, Key.keepUnlockedWithLidClosed, store: store
        )
        _stayAwakeLoggedOut = AppStorage(wrappedValue: false, Key.stayAwakeLoggedOut, store: store)
        _appearanceModeRaw = AppStorage(wrappedValue: AppearanceMode.auto.rawValue, Key.appearanceMode, store: store)
        _autoCheckUpdates = AppStorage(wrappedValue: true, Key.autoCheckUpdates, store: store)
        _updateChannelRaw = AppStorage(wrappedValue: UpdateChannel.stable.rawValue, Key.updateChannel, store: store)
        _defaultDurationSeconds = AppStorage(wrappedValue: -1, Key.defaultDurationSeconds, store: store)
        _sleepBelowBatteryPercent = AppStorage(wrappedValue: 0, Key.sleepBelowBatteryPercent, store: store)
        _dimDisplaysWhenIdle = AppStorage(wrappedValue: false, Key.dimDisplaysWhenIdle, store: store)
        _dimDelayMinutes = AppStorage(wrappedValue: DimDelay.defaultDelay.rawValue, Key.dimDelayMinutes, store: store)
        _preventScreenSaver = AppStorage(wrappedValue: false, Key.preventScreenSaver, store: store)
        _ignoreAutomationInput = AppStorage(wrappedValue: false, Key.ignoreAutomationInput, store: store)
        _dimWithLinkedDevices = AppStorage(wrappedValue: true, Key.dimWithLinkedDevices, store: store)
        _syncWithICloud = AppStorage(wrappedValue: false, Key.syncWithICloud, store: store)
        _syncProfile = AppStorage(wrappedValue: SyncProfiles.shared, Key.syncProfile, store: store)
        _dimDelaySeconds = AppStorage(wrappedValue: 0, Key.dimDelaySeconds, store: store)
        _profileLibrary = AppStorage(wrappedValue: "", Key.profileLibrary, store: store)
        _profileSelection = AppStorage(wrappedValue: "", Key.profileSelection, store: store)

        // @AppStorage drives SwiftUI view updates but does not forward through
        // ObservableObject.objectWillChange. Bridge UserDefaults changes so
        // non-View subscribers (menubar controller, etc.) get Combine signals. Only for
        // these settings: the same store also holds window positions, the hot key, what
        // sync remembers, and what frameworks keep there.
        let values = { Key.allCases.map { store.object(forKey: $0.rawValue) as? NSObject } }
        defaultsObserver = NotificationCenter.default
            .publisher(for: UserDefaults.didChangeNotification, object: store)
            // Not `RunLoop.main`, which waits out a slider drag and leaves its label behind.
            .receive(on: DispatchQueue.main)
            .map { _ in values() }
            .prepend(values())
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var iconStyle: MenuBarIconStyle {
        get { MenuBarIconStyle(rawValue: iconStyleRaw) ?? .defaultStyle }
        set { iconStyleRaw = newValue.rawValue }
    }

    var appearanceMode: AppearanceMode {
        get { AppearanceMode(rawValue: appearanceModeRaw) ?? .auto }
        set { appearanceModeRaw = newValue.rawValue }
    }

    var updateChannel: UpdateChannel {
        get { UpdateChannel(rawValue: updateChannelRaw) ?? .stable }
        set { updateChannelRaw = newValue.rawValue }
    }

    var dimDelay: DimDelay {
        get { DimDelay(rawValue: dimDelayMinutes) ?? .defaultDelay }
        set {
            dimDelayMinutes = newValue.rawValue
            dimDelaySeconds = newValue.rawValue * 60
        }
    }

    /// How long the Mac must go untouched before dimming, in seconds.
    var dimDelayInSeconds: Int {
        get { dimDelaySeconds > 0 ? ProfileSettings.clampedDelay(dimDelaySeconds) : dimDelay.rawValue * 60 }
        set { dimDelaySeconds = ProfileSettings.clampedDelay(newValue) }
    }

    /// The settings a profile changes, as they are now.
    var profileSettings: ProfileSettings {
        get {
            ProfileSettings(
                keepDisplayAwake: keepDisplayAwake,
                dimDisplaysWhenIdle: dimDisplaysWhenIdle,
                dimDelaySeconds: dimDelayInSeconds,
                defaultDurationSeconds: defaultDurationSeconds,
                stayAwakeWithLidClosed: stayAwakeWithLidClosed,
                keepUnlockedWithLidClosed: keepUnlockedWithLidClosed
            )
        }
        set {
            // Only what differs: every write wakes the observers.
            if keepDisplayAwake != newValue.keepDisplayAwake { keepDisplayAwake = newValue.keepDisplayAwake }
            if dimDisplaysWhenIdle != newValue.dimDisplaysWhenIdle {
                dimDisplaysWhenIdle = newValue.dimDisplaysWhenIdle
            }
            if dimDelayInSeconds != newValue.dimDelaySeconds { dimDelayInSeconds = newValue.dimDelaySeconds }
            if defaultDurationSeconds != newValue.defaultDurationSeconds {
                defaultDurationSeconds = newValue.defaultDurationSeconds
            }
            if stayAwakeWithLidClosed != newValue.stayAwakeWithLidClosed {
                stayAwakeWithLidClosed = newValue.stayAwakeWithLidClosed
            }
            if keepUnlockedWithLidClosed != newValue.keepUnlockedWithLidClosed {
                keepUnlockedWithLidClosed = newValue.keepUnlockedWithLidClosed
            }
        }
    }

    /// Round-trips through `defaultDurationSeconds`. Reconstructs canonical
    /// preset cases when the stored value matches one, so Picker tag matching
    /// against `CaffeineDuration.standardPresets` works after a relaunch.
    var defaultDuration: CaffeineDuration {
        get { CaffeineDuration(seconds: defaultDurationSeconds) }
        set {
            defaultDurationSeconds = newValue.timeInterval.map { Int($0) } ?? -1
        }
    }
}

// Takes only an `AppSettings.Key`, so every stored setting is in `Key.allCases`.
private extension AppStorage {
    init(wrappedValue: Value, _ key: AppSettings.Key, store: UserDefaults) where Value == Bool {
        self.init(wrappedValue: wrappedValue, key.rawValue, store: store)
    }

    init(wrappedValue: Value, _ key: AppSettings.Key, store: UserDefaults) where Value == Int {
        self.init(wrappedValue: wrappedValue, key.rawValue, store: store)
    }

    init(wrappedValue: Value, _ key: AppSettings.Key, store: UserDefaults) where Value == String {
        self.init(wrappedValue: wrappedValue, key.rawValue, store: store)
    }
}
