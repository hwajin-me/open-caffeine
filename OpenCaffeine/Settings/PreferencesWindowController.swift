import AppKit
import SwiftUI

enum SettingsWindowSize {
    static let width: CGFloat = 720
    static let minHeight: CGFloat = 460
    /// Tall enough to show every tab without scrolling.
    static let height: CGFloat = 620
}

/// Hosts the SwiftUI `PreferencesScene` in a self-managed AppKit window.
///
/// An AppKit menubar app can't trigger SwiftUI's `Settings` scene without the
/// macOS 14+ "Please use SettingsLink" runtime warning, so we own the window
/// directly and drop the `showSettingsWindow:` selector entirely.
@MainActor
final class PreferencesWindowController: NSObject, NSWindowDelegate {
    private let visibility = SettingsVisibility()
    private var window: NSWindow?
    private let onDockVisibilityChange: (Bool) -> Void
    private let maintenance: MaintenanceActions

    init(onDockVisibilityChange: @escaping (Bool) -> Void, maintenance: MaintenanceActions) {
        self.onDockVisibilityChange = onDockVisibilityChange
        self.maintenance = maintenance
    }

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        window.delegate = self
        FrontPresenter.show(window)
        visibility.isVisible = window.occlusionState.contains(.visible)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        visibility.isVisible = window?.occlusionState.contains(.visible) == true
    }

    func windowWillClose(_ notification: Notification) {
        visibility.isVisible = false
    }

    private func makeWindow() -> NSWindow {
        Self.makeWindow(content: PreferencesScene(
            onDockVisibilityChange: onDockVisibilityChange, maintenance: maintenance, visibility: visibility
        ))
    }

    /// Fixed width, adjustable height, like System Settings.
    static func makeWindow(content: some View) -> NSWindow {
        let hosting = NSHostingController(rootView: content)
        hosting.sizingOptions = [.minSize, .maxSize]
        let window = NSWindow(contentViewController: hosting)
        window.title = "Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.collectionBehavior = .fullScreenNone
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        let available = NSScreen.main?.visibleFrame.height ?? SettingsWindowSize.height
        window.setContentSize(NSSize(
            width: SettingsWindowSize.width, height: min(SettingsWindowSize.height, available)
        ))
        window.center()
        return window
    }
}

@MainActor
final class SettingsVisibility: ObservableObject {
    @Published var isVisible = false
}
