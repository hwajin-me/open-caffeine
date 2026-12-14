import SwiftUI

@main
enum Main {
    static func main() {
        if let mode = CommandLineMode(arguments: CommandLine.arguments) {
            exit(MainActor.assumeIsolated { SystemRemoval.run(mode) })
        }
        OpenCaffeineApp.main()
    }
}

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
