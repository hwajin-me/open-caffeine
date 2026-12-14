import Combine
@testable import OpenCaffeine
import XCTest

@MainActor
final class MenuPanelFocusTests: XCTestCase {
    private func makeFocus(hasLid: Bool = false, needsLidApproval: Bool = false) -> MenuPanelFocus {
        MenuPanelFocus(rows: {
            MenuPanelControl.rows(canExtend: false, hasLid: hasLid, needsLidApproval: needsLidApproval)
        })
    }

    private func press(_ commands: MenuPanelKeyCommand..., on focus: MenuPanelFocus) {
        for command in commands { XCTAssertTrue(focus.handle(command)) }
    }

    // MARK: Layout

    func testRowsMatchThePanel() {
        XCTAssertEqual(
            MenuPanelControl.rows(canExtend: false, hasLid: false, needsLidApproval: true).suffix(4),
            [[.screensaver, .displayOff, .dimNow], [.keepDisplayAwake], [.dimDisplays], [.settings, .about, .quit]]
        )
        XCTAssertEqual(
            MenuPanelControl.rows(canExtend: false, hasLid: true, needsLidApproval: true).suffix(5),
            [[.keepDisplayAwake], [.dimDisplays], [.lidMode], [.approveLidHelper], [.settings, .about, .quit]]
        )
        XCTAssertFalse(
            MenuPanelControl.rows(canExtend: false, hasLid: true, needsLidApproval: false).contains([.approveLidHelper])
        )
    }

    func testEveryDurationChipIsReachable() {
        let controls = MenuPanelControl.rows(canExtend: false, hasLid: false, needsLidApproval: false).flatMap { $0 }
        for duration in CaffeineDuration.standardPresets {
            XCTAssertTrue(controls.contains(.duration(duration)))
        }
        XCTAssertTrue(controls.contains(.customDuration))
        XCTAssertEqual(Set(controls).count, controls.count)
    }

    func testExtendComesRightAfterTheCupWhenItIsShown() {
        var canExtend = true
        let focus = MenuPanelFocus(rows: {
            MenuPanelControl.rows(canExtend: canExtend, hasLid: false, needsLidApproval: false)
        })
        press(.next, .next, on: focus)
        XCTAssertEqual(focus.current, .extend)
        press(.next, on: focus)
        XCTAssertEqual(focus.current, .duration(CaffeineDuration.standardPresets[0]))
        press(.previous, on: focus)
        canExtend = false  // the session ended: the button is gone, so start over
        press(.next, on: focus)
        XCTAssertEqual(focus.current, .stayAwake)
    }

    // MARK: Tab

    func testNothingIsFocusedUntilAKeyIsPressed() {
        let focus = makeFocus()
        XCTAssertNil(focus.current)
        press(.next, on: focus)
        XCTAssertEqual(focus.current, .stayAwake)
        focus.clear()
        XCTAssertNil(focus.current)
        press(.previous, on: focus)
        XCTAssertEqual(focus.current, .quit)
    }

    func testTabVisitsEveryControlOnceAndWrapsAround() {
        let focus = makeFocus(hasLid: true, needsLidApproval: true)
        let controls = MenuPanelControl.rows(canExtend: false, hasLid: true, needsLidApproval: true).flatMap { $0 }
        for control in controls {
            press(.next, on: focus)
            XCTAssertEqual(focus.current, control)
        }
        press(.next, on: focus)
        XCTAssertEqual(focus.current, controls.first)
        press(.previous, on: focus)
        XCTAssertEqual(focus.current, controls.last)
    }

    // MARK: Arrows

    func testArrowsMoveWithinARowAndStopAtItsEnds() {
        let focus = makeFocus()
        press(.previous, .move(.left), on: focus)
        XCTAssertEqual(focus.current, .about)
        press(.move(.left), .move(.left), on: focus)
        XCTAssertEqual(focus.current, .settings)
        press(.move(.right), .move(.right), .move(.right), on: focus)
        XCTAssertEqual(focus.current, .quit)
    }

    func testVerticalArrowsKeepTheHorizontalPlace() {
        let focus = makeFocus()
        press(.previous, .move(.above), .move(.above), .move(.above), on: focus)  // past the two switches
        XCTAssertEqual(focus.current, .displayOff)
        press(.move(.left), .move(.above), on: focus)
        let lastChips = MenuPanelControl.rows(canExtend: false, hasLid: false, needsLidApproval: false)[3]
        XCTAssertEqual(focus.current, lastChips[0])
        press(.move(.below), on: focus)
        XCTAssertEqual(focus.current, .screensaver)
    }

    func testVerticalArrowsStopAtTheTopAndBottom() {
        let focus = makeFocus()
        press(.move(.below), on: focus)
        XCTAssertEqual(focus.current, .stayAwake)
        press(.move(.above), on: focus)
        XCTAssertEqual(focus.current, .stayAwake)
        focus.clear()
        press(.move(.above), .move(.below), on: focus)
        XCTAssertEqual(focus.current, .quit)
    }

    func testStartsOverWhenTheFocusedControlIsGone() {
        var needsApproval = true
        let focus = MenuPanelFocus(rows: {
            MenuPanelControl.rows(canExtend: false, hasLid: true, needsLidApproval: needsApproval)
        })
        press(.previous, .move(.above), on: focus)
        XCTAssertEqual(focus.current, .approveLidHelper)
        needsApproval = false
        press(.move(.right), on: focus)
        XCTAssertEqual(focus.current, .stayAwake)
    }

    // MARK: Space and Return

    func testActivatesOnlyAVisiblyFocusedControl() {
        let focus = makeFocus()
        var activated: [MenuPanelControl] = []
        let subscription = focus.activations.sink { activated.append($0) }
        defer { subscription.cancel() }
        press(.activate, on: focus)
        XCTAssertEqual(focus.current, .stayAwake)
        XCTAssertEqual(activated, [])
        press(.activate, .ignore, on: focus)
        XCTAssertEqual(activated, [.stayAwake])
    }

    func testLeavesOtherKeysAlone() {
        let focus = makeFocus()
        XCTAssertFalse(focus.handle(.passThrough))
        XCTAssertFalse(focus.handle(.close))
        XCTAssertNil(focus.current)
    }
}
