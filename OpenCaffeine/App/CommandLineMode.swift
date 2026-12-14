/// What the app's executable does instead of opening the app, for the Homebrew cask.
///
/// Homebrew runs a cask's `uninstall script:` on upgrade and reinstall too, and
/// doesn't say which it is. Unregistering the helper then would cost the user its
/// approval at every upgrade. So the cask passes `--if-uninstalling`, and the app looks
/// at the command line of the `brew` that (indirectly) started it. Anything but a
/// clear "brew uninstall" leaves the registrations alone: they are harmless without the
/// app, and wrongly removing them isn't. `zap` only runs with `--zap` and needs no check.
enum CommandLineMode: Equatable {
    case removeSystemItems(onlyIfUninstalling: Bool)
    case removeEverything

    /// `nil` for a normal launch, whatever else is on the command line.
    init?(arguments: [String]) {
        if arguments.contains("--remove-everything") {
            self = .removeEverything
        } else if arguments.contains("--remove-system-items") {
            self = .removeSystemItems(onlyIfUninstalling: arguments.contains("--if-uninstalling"))
        } else {
            return nil
        }
    }

    /// - Parameter ancestors: Command lines of the processes above this one.
    func scope(ancestors: () -> [String]) -> AppRemoval.Scope? {
        switch self {
        case .removeEverything:
            return .everything
        case .removeSystemItems(let onlyIfUninstalling):
            return !onlyIfUninstalling || ancestors().contains(where: Self.isBrewUninstall) ? .systemItems : nil
        }
    }

    /// Matches "…/ruby … …/Homebrew/brew.rb uninstall open-caffeine", and the aliases.
    static func isBrewUninstall(_ commandLine: String) -> Bool {
        let words = commandLine.split(separator: " ")
        guard let brew = words.firstIndex(where: { $0.hasSuffix("/brew.rb") }) else { return false }
        let command = words[(brew + 1)...].first { !$0.hasPrefix("-") }
        return command.map { ["uninstall", "remove", "rm"].contains($0) } ?? false
    }
}
