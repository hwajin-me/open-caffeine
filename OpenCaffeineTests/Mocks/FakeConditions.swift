import Combine
import Foundation
@testable import OpenCaffeine

/// What a test says the Mac's conditions are.
@MainActor
final class FakeConditions: ConditionReading {
    var network: String?
    var coordinate: ConditionContext.Coordinate?
    var power: PowerStatus?
    var processes: Set<String> = []
    var date = Date(timeIntervalSince1970: 1_800_000_000)
    var focusProfile: String?
    var externalDisplay = false
    private(set) var prepared: [ConditionNeeds] = []
    private(set) var reads: [ConditionNeeds] = []
    let subject = PassthroughSubject<Void, Never>()

    var changes: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }

    func prepare(_ needs: ConditionNeeds, preview: ConditionNeeds) {
        prepared.append(needs.union(preview))
    }

    /// Like the real one, reads only what is needed.
    func read(_ needs: ConditionNeeds, device: String) -> ConditionContext {
        reads.append(needs)
        return ConditionContext(
            device: device,
            network: needs.contains(.network) ? network : nil,
            coordinate: needs.contains(.location) ? coordinate : nil,
            power: needs.contains(.power) ? power : nil,
            processes: needs.contains(.processes) ? processes : [],
            date: date,
            focusProfile: focusProfile,
            externalDisplay: needs.contains(.displays) ? externalDisplay : nil
        )
    }
}

/// Ticks by hand.
final class ManualTicker {
    private(set) var interval: TimeInterval?
    private var work: (@MainActor () -> Void)?
    private(set) var cancelled = 0

    var isRunning: Bool { work != nil }

    func start(_ interval: TimeInterval, _ work: @escaping @MainActor () -> Void) -> AnyCancellable {
        self.interval = interval
        self.work = work
        return AnyCancellable { [weak self] in
            self?.work = nil
            self?.cancelled += 1
        }
    }

    @MainActor
    func fire() {
        work?()
    }
}
