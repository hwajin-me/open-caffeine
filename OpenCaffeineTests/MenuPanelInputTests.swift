import AppKit
@testable import OpenCaffeine
import XCTest

final class MenuPanelInputTests: XCTestCase {
    private func command(
        _ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false, appIsActive: Bool = false
    ) -> MenuPanelKeyCommand {
        .command(keyCode: keyCode, modifiers: modifiers, isRepeat: isRepeat, appIsActive: appIsActive)
    }

    func testNavigationKeys() {
        XCTAssertEqual(command(48), .next)
        XCTAssertEqual(command(48, .shift), .previous)
        // Arrow keys always carry these two flags.
        let arrow: NSEvent.ModifierFlags = [.numericPad, .function]
        XCTAssertEqual(command(123, arrow), .move(.left))
        XCTAssertEqual(command(124, arrow), .move(.right))
        XCTAssertEqual(command(125, arrow), .move(.below))
        XCTAssertEqual(command(126, arrow), .move(.above))
        XCTAssertEqual(command(48, .capsLock), .next)
    }

    func testSpaceReturnAndEnterActivateOncePerPress() {
        for key: UInt16 in [49, 36, 76] {
            XCTAssertEqual(command(key), .activate)
            XCTAssertEqual(command(key, isRepeat: true), .ignore)
        }
    }

    func testEscapeCloses() {
        XCTAssertEqual(command(53), .close)
        XCTAssertEqual(command(53, appIsActive: true), .close)
    }

    /// Cmd-Q must never quit Open Caffeine while another app is in front.
    func testCommandShortcutsBelongToTheActiveApp() {
        XCTAssertEqual(command(12, .command), .close)
        XCTAssertEqual(command(12, .command, appIsActive: true), .passThrough)
    }

    func testOtherKeysAreLeftAlone() {
        XCTAssertEqual(command(0), .passThrough)
        XCTAssertEqual(command(49, [.control, .option]), .passThrough)  // VoiceOver's click
    }

    func testClicksOutsideCloseThePanel() {
        XCTAssertTrue(MenuPanelDismissal.closes(onClickAt: .elsewhere, isLeftButton: true))
        XCTAssertTrue(MenuPanelDismissal.closes(onClickAt: .elsewhere, isLeftButton: false))
        XCTAssertFalse(MenuPanelDismissal.closes(onClickAt: .panel, isLeftButton: true))
    }

    /// The button's action toggles the panel; closing first would reopen it.
    func testLeftClickOnTheStatusItemIsLeftToItsAction() {
        XCTAssertFalse(MenuPanelDismissal.closes(onClickAt: .statusItem, isLeftButton: true))
        XCTAssertTrue(MenuPanelDismissal.closes(onClickAt: .statusItem, isLeftButton: false))
    }

    func testLosingTheKeyboardClosesUnlessAClickDecides() {
        XCTAssertTrue(MenuPanelDismissal.closesOnKeyLoss(pressedMouseButtons: 0))
        XCTAssertFalse(MenuPanelDismissal.closesOnKeyLoss(pressedMouseButtons: 1))
    }
}
