import Foundation

/// The lid helper as Settings shows it.
enum LidHelperState: Equatable {
    case installed, needsApproval, notInstalled, installing, failed

    var text: String {
        switch self {
        case .installed: "Installed and allowed."
        case .installing: "Installing the helper. This can take about 30 seconds."
        case .failed: "Installation failed. Open the app from Applications and try again."
        case .needsApproval: "Waiting to be allowed in System Settings › General › Login Items."
        case .notInstalled: "Not installed. It is installed when lid mode is first turned on."
        }
    }
}

/// Actions in Settings › Maintenance.
struct MaintenanceActions {
    var removeApp: () -> Void = {}
    /// `nil` on a Mac without a lid, which has no helper.
    var reinstallHelper: (() -> Void)?
    var helperState: () -> LidHelperState? = { nil }
}
