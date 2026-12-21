import Foundation

/// The lid helper as Settings shows it.
enum LidHelperState: Equatable {
    case installed, needsApproval, notInstalled

    var text: String {
        switch self {
        case .installed: "Installed and allowed."
        case .needsApproval: "Waiting to be allowed in System Settings › General › Login Items."
        case .notInstalled: "Not installed. It is installed when lid mode is first turned on."
        }
    }
}

/// What Settings › General › Maintenance can do; the app delegate does it.
struct MaintenanceActions {
    var removeApp: () -> Void = {}
    /// `nil` on a Mac without a lid, which has no helper.
    var reinstallHelper: (() -> Void)?
    var helperState: () -> LidHelperState? = { nil }
}
