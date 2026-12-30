import AppKit
import SwiftUI

/// Floats the menu surface in a borderless, transparent panel positioned under
/// the status-bar button. A transparent window lets the SwiftUI `.glassEffect`
/// refract the desktop behind it — an `NSPopover`'s opaque backdrop cannot.
/// While open it has the keyboard, but the user's current app stays active.
/// Closes on Esc, on any click outside, and when it loses the keyboard.
/// Presentation shell — excluded from coverage; the rules live in
/// `MenuPanelKeyCommand`, `MenuPanelDismissal` and `MenuPanelFocus`.
@MainActor
final class MenuPanelController {
    private let panel: MenuPanelWindow
    private let focus: MenuPanelFocus
    private var monitors: [Any] = []
    private var isOpen = false
    private let heightLimit = PanelHeightLimit()
    private weak var statusItemWindow: NSWindow?
    /// Our own window that had the keyboard before the panel, e.g. Settings.
    private weak var previousKeyWindow: NSWindow?
    private let onOpen: @MainActor () -> Void
    private let onClose: @MainActor () -> Void

    /// `onOpen` runs before the panel appears and `onClose` after it is hidden, so
    /// per-open work (like the panel clock) runs only while the panel is visible.
    init(
        rootView: some View,
        focus: MenuPanelFocus,
        onOpen: @escaping @MainActor () -> Void = {},
        onClose: @escaping @MainActor () -> Void = {}
    ) {
        self.focus = focus
        self.onOpen = onOpen
        self.onClose = onClose
        panel = MenuPanelWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 480),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false  // the card draws its own
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.animationBehavior = .utilityWindow
        panel.setAccessibilityLabel("Open Caffeine")  // it has no title for VoiceOver to read

        let space = MenuPanelPlacement.shadowSpace
        let card = PanelHeightLimiter(limit: heightLimit, content: rootView)
        let hosting = NSHostingView(rootView: card.padding(EdgeInsets(
            top: space.top, leading: space.left, bottom: space.bottom, trailing: space.right
        )))
        hosting.frame.size = hosting.fittingSize
        panel.contentView = hosting
        panel.setContentSize(hosting.fittingSize)

        panel.onKeyDown = { [focus] in focus.handle(Self.command(for: $0)) }
        panel.onMouseDown = { [focus] in focus.clear() }  // the ring is for keyboard use only
        panel.onResignKey = { [weak self] in
            guard MenuPanelDismissal.closesOnKeyLoss(pressedMouseButtons: NSEvent.pressedMouseButtons) else { return }
            self?.close()
        }
    }

    var isVisible: Bool { panel.isVisible }

    func toggle(below button: NSStatusBarButton) {
        if isVisible { close() } else { open(below: button) }
    }

    func open(below button: NSStatusBarButton) {
        guard let hosting = panel.contentView else { return }
        // Show the current state at once instead of animating to it from the last one.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { onOpen() }
        let visibleFrame = (button.window?.screen ?? NSScreen.main)?.visibleFrame
        let size = fittingSize(of: hosting, visibleFrame: visibleFrame)
        panel.setContentSize(size)
        if let window = button.window {
            let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
            panel.setFrameOrigin(MenuPanelPlacement.windowOrigin(forCardAt: MenuPanelPlacement.origin(
                below: rect, panelSize: MenuPanelPlacement.cardSize(in: size), visibleFrame: visibleFrame
            )))
        }
        statusItemWindow = button.window
        previousKeyWindow = NSApp.isActive ? NSApp.keyWindow : nil
        focus.clear()
        isOpen = true
        hosting.layoutSubtreeIfNeeded()  // or the first frame could show the old state
        panel.orderFrontRegardless()
        panel.makeKey()  // a non-activating panel: the app itself stays in the background
        installMonitors()
    }

    /// The window's size, with the card made to scroll if the screen is too short for it.
    private func fittingSize(of hosting: NSView, visibleFrame: CGRect?) -> NSSize {
        heightLimit.height = nil
        let size = hosting.fittingSize
        heightLimit.height = MenuPanelPlacement.limitedHeight(
            forCardHeight: MenuPanelPlacement.cardSize(in: size).height, visibleFrame: visibleFrame
        )
        return heightLimit.height == nil ? size : hosting.fittingSize
    }

    func close() {
        guard isOpen else { return }
        isOpen = false  // first: hiding the panel also makes it lose the keyboard
        removeMonitors()
        let hadKeyboard = panel.isKeyWindow
        panel.orderOut(nil)
        focus.clear()
        onClose()
        // With another app active, macOS gives the keyboard back to it by itself.
        if hadKeyboard, NSApp.isActive, let previousKeyWindow, previousKeyWindow.isVisible {
            previousKeyWindow.makeKey()
        }
        previousKeyWindow = nil
    }

    // MARK: Events

    /// The global monitor sees clicks in other apps; the local one sees clicks and
    /// keys in our own windows.
    private func installMonitors() {
        removeMonitors()
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let global = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] event in
            MainActor.assumeIsolated { self?.handleClick(event, isOwnWindow: false) }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown)) { [weak self] event in
            MainActor.assumeIsolated { self?.handleLocalEvent(event) == true } ? nil : event
        }
        monitors = [global, local].compactMap { $0 }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    /// Returns whether the event was used up. Closing keys are caught here, before the
    /// main menu sees them; the others go on to the panel.
    private func handleLocalEvent(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else {
            handleClick(event, isOwnWindow: true)
            return false
        }
        guard Self.command(for: event) == .close else { return false }
        close()
        return true
    }

    private func handleClick(_ event: NSEvent, isOwnWindow: Bool) {
        let target = clickTarget(of: isOwnWindow ? event.window : nil, at: event.locationInWindow)
        if MenuPanelDismissal.closes(onClickAt: target, isLeftButton: event.type == .leftMouseDown) { close() }
    }

    private func clickTarget(of window: NSWindow?, at point: NSPoint) -> MenuPanelDismissal.ClickTarget {
        if let window {
            if window === panel {
                let onCard = MenuPanelPlacement.cardContains(point, windowSize: window.frame.size)
                return onCard ? .panel : .elsewhere
            }
            // Each display's menu bar shows the status item in a window of its own.
            return window === statusItemWindow || window.level == .statusBar ? .statusItem : .elsewhere
        }
        // One point larger: the pointer can rest on the screen's very top edge.
        let statusItem = statusItemWindow?.frame.insetBy(dx: 0, dy: -1)
        return statusItem?.contains(NSEvent.mouseLocation) == true ? .statusItem : .elsewhere
    }

    private static func command(for event: NSEvent) -> MenuPanelKeyCommand {
        .command(
            keyCode: event.keyCode,
            modifiers: event.modifierFlags,
            isRepeat: event.isARepeat,
            appIsActive: NSApp.isActive
        )
    }
}

/// Tells the panel's view how much height it may take.
private final class PanelHeightLimit: ObservableObject {
    @Published var height: CGFloat?
}

private struct PanelHeightLimiter<Content: View>: View {
    @ObservedObject var limit: PanelHeightLimit
    let content: Content

    var body: some View { content.environment(\.panelHeightLimit, limit.height) }
}

/// A borderless window can't take the keyboard unless it says so.
private final class MenuPanelWindow: NSPanel {
    /// Returns whether the key was used up.
    var onKeyDown: ((NSEvent) -> Bool)?
    var onMouseDown: (() -> Void)?
    var onResignKey: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            if onKeyDown?(event) == true { return }
        case .leftMouseDown, .rightMouseDown:
            onMouseDown?()
        default:
            break
        }
        super.sendEvent(event)
    }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }
}

#if DEBUG
#Preview("Short display") {
    @Previewable @StateObject var limit = PanelHeightLimit()
    PanelHeightLimiter(limit: limit, content: PanelCanvas(.minutes(30)))
        .onAppear { limit.height = 330 }
}
#endif
