import Foundation

/// Drives the Feedback tab: owns the draft, validation gating, and the
/// submission state machine. Networking is delegated to `FeedbackSubmitting`.
@MainActor
final class FeedbackViewModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case sending
        case success
        case failed(String)
    }

    @Published var draft: FeedbackDraft {
        didSet {
            clearTerminalPhase()
            if !uploaded.isEmpty, draft.screenshots != oldValue.screenshots {
                uploaded = uploaded.filter { id, _ in draft.screenshots.contains { $0.id == id } }
            }
        }
    }
    @Published private(set) var phase: Phase = .idle
    @Published var attachmentNotice: String?
    @Published private(set) var isLoadingScreenshots = false

    // Only references for this draft, never a second copy of the screenshot bytes.
    private var uploaded: [UUID: ScreenshotRef] = [:]
    private let service: FeedbackSubmitting
    private let loadScreenshot: @Sendable (URL) -> PendingScreenshot?

    init(
        service: FeedbackSubmitting,
        draft: FeedbackDraft = FeedbackDraft(),
        loadScreenshot: @escaping @Sendable (URL) -> PendingScreenshot? = { PendingScreenshot.load(from: $0) }
    ) {
        self.service = service
        self.draft = draft
        self.loadScreenshot = loadScreenshot
    }

    /// Waits for images that are still loading, so none is left out.
    var canSend: Bool {
        draft.canSend && canEdit && !isLoadingScreenshots
    }

    /// What is being sent must not change under the user's hands.
    var canEdit: Bool { phase != .sending }

    var canAddScreenshots: Bool {
        canEdit && !isLoadingScreenshots && freeSlots > 0
    }

    private var freeSlots: Int {
        max(0, FeedbackDraft.maxScreenshots - draft.screenshots.count)
    }

    func selectRating(_ value: Int) {
        guard canEdit else { return }
        draft.rating = (draft.rating == value) ? nil : value
    }

    /// Reads the picked files in the background and attaches as many as fit.
    func attachScreenshots(from urls: [URL]) async {
        guard canEdit, !isLoadingScreenshots, !urls.isEmpty else { return }
        isLoadingScreenshots = true
        let slots = freeSlots
        let batch = await Task.detached(priority: .userInitiated) { [loadScreenshot] in
            ScreenshotBatch.load(urls, slots: slots, using: loadScreenshot)
        }.value
        isLoadingScreenshots = false
        addScreenshots(batch.accepted, rejectedCount: batch.rejectedCount, unreadCount: batch.unreadCount)
    }

    /// Checks the free slots itself: they may have changed while the images loaded.
    func addScreenshots(_ shots: [PendingScreenshot], rejectedCount: Int = 0, unreadCount: Int = 0) {
        guard canEdit else { return }
        let fitting = shots.prefix(freeSlots)
        if !fitting.isEmpty { draft.screenshots.append(contentsOf: fitting) }
        attachmentNotice = attachmentMessage(
            rejected: rejectedCount, overflow: shots.count - fitting.count + unreadCount
        )
    }

    func removeScreenshot(_ id: UUID) {
        guard canEdit else { return }
        draft.screenshots.removeAll { $0.id == id }
        attachmentNotice = nil
    }

    func send() async {
        guard canSend else { return }
        let sent = draft  // one consistent version, whatever happens to `draft` meanwhile
        phase = .sending
        do {
            var refs: [ScreenshotRef] = []
            for shot in sent.screenshots {
                if let existing = uploaded[shot.id] {
                    refs.append(existing)
                } else {
                    let reference = try await service.uploadScreenshot(shot)
                    if draft.screenshots.contains(shot) { uploaded[shot.id] = reference }
                    refs.append(reference)
                }
            }
            let comment = sent.trimmedComment.isEmpty ? nil : sent.trimmedComment
            let email = sent.trimmedEmail.isEmpty ? nil : sent.trimmedEmail
            _ = try await service.submit(rating: sent.rating, comment: comment,
                                         email: email, screenshots: refs)
            uploaded.removeAll()
            if draft == sent { draft = FeedbackDraft() }  // keep text that was never sent
            attachmentNotice = nil
            phase = .success
        } catch {
            // A validation error may be a rejected reference. Allow the next send to replace it.
            if case FeedbackError.validation = error { uploaded.removeAll() }
            phase = .failed(message(for: error))
        }
    }

    private func attachmentMessage(rejected: Int, overflow: Int) -> String? {
        var parts: [String] = []
        if rejected > 0 {
            let files = rejected == 1 ? "1 file" : "\(rejected) files"
            parts.append("Skipped \(files). Attach working images under 10 MB.")
        }
        if overflow > 0 {
            parts.append("You can attach up to \(FeedbackDraft.maxScreenshots) screenshots.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private func clearTerminalPhase() {
        if phase == .success || isFailed(phase) {
            phase = .idle
        }
    }

    private func isFailed(_ phase: Phase) -> Bool {
        if case .failed = phase { return true }
        return false
    }

    private func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription
            ?? "Something went wrong. Please try again."
    }
}
