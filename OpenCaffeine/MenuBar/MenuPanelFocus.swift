import Combine

/// Everything in the menu panel that can be clicked or operated from the keyboard.
enum MenuPanelControl: Hashable {
    case stayAwake
    /// "+15 min" for the running session.
    case extend
    case duration(CaffeineDuration)
    case customDuration
    case screensaver
    case displayOff
    case dimNow
    case keepDisplayAwake
    case dimDisplays
    case lidMode
    case approveLidHelper
    case settings
    case about
    case quit

    /// How many duration chips fit in one row of the panel.
    static let chipsPerRow = 4

    /// How much longer `extend` makes the session.
    static let extensionMinutes = 15

    /// The controls as they are laid out: top to bottom, left to right.
    static func rows(canExtend: Bool, hasLid: Bool, needsLidApproval: Bool) -> [[MenuPanelControl]] {
        let chips = CaffeineDuration.standardPresets.map(MenuPanelControl.duration) + [.customDuration]
        var rows: [[MenuPanelControl]] = [[.stayAwake]]
        if canExtend { rows.append([.extend]) }
        rows += stride(from: 0, to: chips.count, by: chipsPerRow).map {
            Array(chips[$0..<min($0 + chipsPerRow, chips.count)])
        }
        rows += [[.screensaver, .displayOff, .dimNow], [.keepDisplayAwake], [.dimDisplays]]
        if hasLid { rows.append([.lidMode]) }
        if hasLid, needsLidApproval { rows.append([.approveLidHelper]) }
        rows.append([.settings, .about, .quit])
        return rows
    }
}

/// Which panel control the keyboard is on.
///
/// The panel moves its own focus instead of using SwiftUI's: SwiftUI buttons only
/// take focus when "Keyboard navigation" is on in System Settings (it is off by
/// default), and then the first one shows a ring as soon as the panel opens. Here
/// nothing is focused until a navigation key is pressed, as in a menu.
@MainActor
final class MenuPanelFocus: ObservableObject {
    @Published private(set) var current: MenuPanelControl?
    /// Sends the focused control when the user presses Space or Return.
    let activations = PassthroughSubject<MenuPanelControl, Never>()

    private let rows: () -> [[MenuPanelControl]]

    init(rows: @escaping () -> [[MenuPanelControl]]) {
        self.rows = rows
    }

    func clear() {
        if current != nil { current = nil }
    }

    /// Returns whether the key was used up.
    func handle(_ command: MenuPanelKeyCommand) -> Bool {
        switch command {
        case .next: step(by: 1)
        case .previous: step(by: -1)
        case .move(let direction): move(direction)
        case .activate: activate()
        case .ignore: break
        case .close, .passThrough: return false
        }
        return true
    }

    /// Where the focus is, or `nil` if there is none or that control has gone away.
    private func position(in rows: [[MenuPanelControl]]) -> (row: Int, column: Int)? {
        for (row, controls) in rows.enumerated() {
            if let column = controls.firstIndex(where: { $0 == current }) { return (row, column) }
        }
        return nil
    }

    private func step(by offset: Int) {
        let controls = rows().flatMap { $0 }
        guard let index = controls.firstIndex(where: { $0 == current }) else {
            current = offset > 0 ? controls.first : controls.last
            return
        }
        current = controls[(index + offset + controls.count) % controls.count]
    }

    private func move(_ direction: MenuPanelKeyCommand.Direction) {
        let rows = rows()
        guard let (row, column) = position(in: rows) else {
            return step(by: direction == .below || direction == .right ? 1 : -1)
        }
        switch direction {
        case .left: current = rows[row][max(column - 1, 0)]
        case .right: current = rows[row][min(column + 1, rows[row].count - 1)]
        case .above: moveVertically(from: (row, column), to: row - 1, in: rows)
        case .below: moveVertically(from: (row, column), to: row + 1, in: rows)
        }
    }

    /// Rows hold different numbers of controls, so this picks the one nearest to the
    /// same horizontal place.
    private func moveVertically(
        from origin: (row: Int, column: Int), to row: Int, in rows: [[MenuPanelControl]]
    ) {
        guard rows.indices.contains(row) else { return }
        let place = (Double(origin.column) + 0.5) / Double(rows[origin.row].count)
        current = rows[row][Int(place * Double(rows[row].count))]
    }

    /// With nothing focused yet, shows where the keyboard is rather than acting on a
    /// control the user can't see is selected.
    private func activate() {
        if position(in: rows()) != nil, let current {
            activations.send(current)
        } else {
            step(by: 1)
        }
    }
}
