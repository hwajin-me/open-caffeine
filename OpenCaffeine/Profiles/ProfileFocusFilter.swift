import AppIntents
import Combine
import Foundation

/// The profile that the Focus that is on names in its Open Caffeine filter. Kept in this
/// Mac's preferences, as macOS tells only when a Focus starts or ends.
@MainActor
enum FocusFilterState {
    private static let key = "focusFilterProfile"
    static var onChange: (() -> Void)?

    static var profile: String? {
        UserDefaults.standard.string(forKey: key)
    }

    static func set(_ profile: String?) {
        guard profile != self.profile else { return }
        UserDefaults.standard.set(profile, forKey: key)
        onChange?()
    }

    /// At launch: a Focus may have started or ended while the app wasn't running.
    static func refresh() {
        Task {
            let filter = try? await ProfileFocusFilter.current
            set(filter?.profile?.id)
        }
    }
}

/// Added in System Settings › Focus › Focus Filters. While that Focus is on, the
/// "Focus" condition of the profile it names holds. When the Focus ends, macOS runs it
/// again without a profile.
struct ProfileFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Open Caffeine Profile"
    static let description: IntentDescription? = IntentDescription(
        "Turns on the Focus condition of an Open Caffeine profile while this Focus is on."
    )

    @Parameter(title: "Profile")
    var profile: ProfileEntity?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: profile.map { "\($0.name)" } ?? "No profile")
    }

    func perform() async throws -> some IntentResult {
        let id = profile?.id
        await MainActor.run { FocusFilterState.set(id) }
        return .result()
    }
}

struct ProfileEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Open Caffeine Profile"
    static let defaultQuery = ProfileEntityQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ProfileEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ProfileEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [ProfileEntity] {
        let text = UserDefaults.standard.string(forKey: AppSettings.profileLibraryKey) ?? ""
        return (ProfileLibrary(text: text)?.profiles ?? []).map { ProfileEntity(id: $0.id, name: $0.name) }
    }
}

extension ProfileEngine {
    /// The app's own.
    static let shared = ProfileEngine(
        settings: .shared,
        sources: SystemConditionSources.shared,
        tick: { interval, work in
            let timer = Timer(timeInterval: interval, repeats: true) { _ in MainActor.assumeIsolated { work() } }
            timer.tolerance = interval / 4
            RunLoop.main.add(timer, forMode: .common)
            return AnyCancellable { timer.invalidate() }
        }
    )
}

extension SystemConditionSources {
    static let shared = SystemConditionSources()
}
