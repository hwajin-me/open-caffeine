import SwiftUI

@main
enum Main {
    static func main() {
        #if DEBUG
        if CanvasHost.running {
            CanvasHost.main()
            return
        }
        #endif
        if let mode = CommandLineMode(arguments: CommandLine.arguments) {
            exit(MainActor.assumeIsolated { SystemRemoval.run(mode) })
        }
        OpenCaffeineApp.main()
    }
}

#if DEBUG
// Do not construct AppDelegate or start system services in Xcode Canvas.
struct CanvasHost: App {
    static let running = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    var body: some Scene { Settings { EmptyView() } }
}
#endif

struct OpenCaffeineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // An App needs a scene, but the real window belongs to
        // `PreferencesWindowController`. Replacing the menu command sends Cmd-comma
        // there too, so this scene's own window never opens.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { appDelegate.showPreferences() }
                        .keyboardShortcut(",", modifiers: .command)
                }
            }
    }
}
