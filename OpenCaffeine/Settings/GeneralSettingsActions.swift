import Foundation

/// What the user must know about "Start at login".
enum LoginItemNotice: Equatable {
    case needsApproval
    case couldNotTurnOn
    case couldNotTurnOff

    var text: String {
        switch self {
        case .needsApproval: return "Allow Open Caffeine in System Settings to finish."
        case .couldNotTurnOn: return "macOS didn't add Open Caffeine to your login items."
        case .couldNotTurnOff: return "macOS didn't remove Open Caffeine from your login items."
        }
    }
}

/// Side-effecting actions behind the General settings controls, extracted from the
/// view so the login-item sync and dock-visibility wiring are unit-testable without
/// rendering SwiftUI. The view's bindings delegate here.
@MainActor
struct GeneralSettingsActions {
    let settings: AppSettings
    let loginItem: LoginItemManager
    let onDockVisibilityChange: (Bool) -> Void

    /// The setting only changes if the login item does.
    func setStartAtLogin(_ enabled: Bool) -> LoginItemNotice? {
        guard loginItem.sync(enabled: enabled) else { return enabled ? .couldNotTurnOn : .couldNotTurnOff }
        settings.startAtLogin = enabled
        return loginItemNotice()
    }

    /// Approval is given or taken away in System Settings, so ask again when coming back.
    func loginItemNotice() -> LoginItemNotice? {
        settings.startAtLogin && loginItem.needsApproval ? .needsApproval : nil
    }

    func setShowInDock(_ visible: Bool) {
        settings.showIconInDock = visible
        onDockVisibilityChange(visible)
    }
}
