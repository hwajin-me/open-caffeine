import AppKit
import SwiftUI

/// A quiet, centered About window: the app icon, name, version, a one-line
/// description, links to the repository and license, and the credits. The window is
/// retained statically so re-opening reuses it. Presentation shell — excluded from
/// the coverage gate.
@MainActor
enum AboutPanel {
    private static var window: NSWindow?

    static func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        FrontPresenter.show(window)
    }

    private static func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: AboutView()))
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}

struct AboutView: View {
    private static let repoURL = "https://github.com/hwajin-me/open-caffeine"
    private static let licenseURL = "https://github.com/hwajin-me/open-caffeine/blob/main/LICENSE"

    private func open(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }
    private var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    var body: some View {
        VStack(spacing: 0) {
            Image("AppGlyph")
                .resizable().frame(width: 96, height: 96)
                .accessibilityHidden(true)  // decorative: the name is right below it

            Text("Open Caffeine").font(.system(size: 22, weight: .semibold)).padding(.top, 12)
            Text("Version \(version) (\(build))").foregroundStyle(.secondary).padding(.top, 2)

            Text("Keeps your Mac awake for as long as you need.").padding(.top, 16)

            HStack(spacing: 8) {
                Button("GitHub") { open(Self.repoURL) }
                Button("License") { open(Self.licenseURL) }
            }
            .padding(.top, 20)

            Text("Created by Hoon Choi\nOpen source under the MIT License")
                .font(.macSubheadline)
                .foregroundStyle(.secondary)
                .padding(.top, 20)
        }
        .font(.macBody)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.top, 12)  // the title bar adds its own height
        .padding(.bottom, 24)
        .frame(width: 340)
    }
}

#if DEBUG
#Preview("About") { AboutView() }
#endif
