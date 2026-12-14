import AppKit

/// Puts our windows and alerts in front of the app the user is in. A menu-bar app
/// is normally not the active one, and an inactive app's window can open behind
/// others or without the keyboard. Presentation shell — excluded from coverage
/// (`runModal()` blocks the test runner).
@MainActor
enum FrontPresenter {
    static func show(_ window: NSWindow) {
        if let frame = WindowPlacement.rescuedFrame(
            for: window.frame,
            screens: NSScreen.screens.map(\.visibleFrame),
            preferred: NSScreen.main?.visibleFrame
        ) {
            window.setFrame(frame, display: false)
        }
        activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// Shows `alert` and waits for the answer. `field`, if given, gets the keyboard.
    @discardableResult
    static func runModal(_ alert: NSAlert, focusing field: NSTextField? = nil) -> NSApplication.ModalResponse {
        alert.layout()  // creates the buttons first, so they don't take over the focus below
        let window = alert.window
        if let field { window.initialFirstResponder = field }

        // Activation finishes only after the alert is up, so claim the keyboard
        // again once it has, and once the alert is running.
        let takeKeyboard = {
            window.orderFrontRegardless()
            window.makeKey()
            if let field, field.currentEditor() == nil { window.makeFirstResponder(field) }
        }
        let observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil
        ) { _ in MainActor.assumeIsolated(takeKeyboard) }
        defer { NotificationCenter.default.removeObserver(observer) }
        RunLoop.main.perform(inModes: [.modalPanel]) { MainActor.assumeIsolated(takeKeyboard) }

        activate()
        return alert.runModal()
    }

    /// Not plain `activate()`: that only asks, and the app in front may keep its place.
    private static func activate() {
        NSApp.activate(ignoringOtherApps: true)
    }
}
