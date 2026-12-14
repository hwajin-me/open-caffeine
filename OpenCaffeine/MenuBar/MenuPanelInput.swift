import AppKit

/// What a key press means to the open menu panel.
enum MenuPanelKeyCommand: Equatable {
    enum Direction { case above, below, left, right }

    case next
    case previous
    case move(Direction)
    case activate
    case close
    /// Used up without doing anything.
    case ignore
    /// Not the panel's business: handled as usual.
    case passThrough

    /// The panel takes the keyboard while another app stays active. Command
    /// shortcuts are then meant for that app: running them here could quit Open
    /// Caffeine, so they only close the panel, which hands the keyboard back.
    static func command(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        isRepeat: Bool = false,
        appIsActive: Bool
    ) -> MenuPanelKeyCommand {
        let modifiers = modifiers.intersection([.command, .control, .option, .shift])
        if modifiers.contains(.command) { return appIsActive ? .passThrough : .close }
        switch (keyCode, modifiers) {
        case (Key.escape, []): return .close
        case (Key.tab, []): return .next
        case (Key.tab, .shift): return .previous
        case (Key.space, []), (Key.returnKey, []), (Key.enter, []):
            return isRepeat ? .ignore : .activate  // holding the key must not flip a switch back and forth
        case (Key.leftArrow, []): return .move(.left)
        case (Key.rightArrow, []): return .move(.right)
        case (Key.downArrow, []): return .move(.below)
        case (Key.upArrow, []): return .move(.above)
        default: return .passThrough
        }
    }

    private enum Key {
        static let returnKey: UInt16 = 36
        static let tab: UInt16 = 48
        static let space: UInt16 = 49
        static let escape: UInt16 = 53
        static let enter: UInt16 = 76
        static let leftArrow: UInt16 = 123
        static let rightArrow: UInt16 = 124
        static let downArrow: UInt16 = 125
        static let upArrow: UInt16 = 126
    }
}

/// When the open menu panel goes away on its own.
enum MenuPanelDismissal {
    enum ClickTarget { case panel, statusItem, elsewhere }

    /// A left click on the status item is left to the button's own action, which
    /// toggles the panel. Closing here too would make that action open it again.
    static func closes(onClickAt target: ClickTarget, isLeftButton: Bool) -> Bool {
        switch target {
        case .panel: return false
        case .statusItem: return !isLeftButton
        case .elsewhere: return true
        }
    }

    /// Losing the keyboard, e.g. by switching apps, closes the panel like a menu.
    /// While a mouse button is down the click decides instead (see above).
    static func closesOnKeyLoss(pressedMouseButtons: Int) -> Bool {
        pressedMouseButtons == 0
    }
}
