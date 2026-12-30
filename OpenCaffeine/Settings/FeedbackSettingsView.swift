import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The "Feedback" preferences tab: a 1–4 face rating, comment, email, and
/// screenshot attachments, submitted to Usero. View shell — excluded from the
/// coverage gate; logic lives in `FeedbackViewModel` / `Feedback*` types.
struct FeedbackSettingsView: View {
    @ObservedObject var model: FeedbackViewModel

    var body: some View {
        VStack(spacing: 0) {
            SettingsForm {
                ratingSection
                tellUsMoreSection
            }
            .disabled(!model.canEdit)
            Divider()
            sendSection.padding(.horizontal, 20).padding(.vertical, 12)
        }
    }

    // MARK: Rating

    private var ratingSection: some View {
        Section {
            LabeledContent {
                FaceRatingRow(selection: model.draft.rating, onSelect: model.selectRating)
            } label: {
                SettingsLabel("How do you like Open Caffeine?", subtitle: "From poor to great.")
            }
        }
    }

    // MARK: Tell us more

    private var tellUsMoreSection: some View {
        Section {
            commentField
            emailField
            screenshotField
        } header: {
            Text("Tell Us More")
            Text("All optional. We use your email only to reply.")
        }
    }

    private var commentField: some View {
        fieldContainer(title: "Comment") {
            TextField("Comment", text: $model.draft.comment,
                      prompt: Text("What's working well? What would you change?"), axis: .vertical)
                .textFieldStyle(.plain)
                .labelsHidden()
                .lineLimit(3...6)
                .accessibilityLabel("Comment")
                .modifier(InputBackground())
        }
    }

    private var emailField: some View {
        fieldContainer(title: "Email") {
            VStack(alignment: .leading, spacing: 4) {
                // Verbatim: a plain string literal turns the address into a blue link.
                TextField("Email", text: $model.draft.email, prompt: Text(verbatim: "you@example.com"))
                    .textContentType(.emailAddress)
                    .accessibilityLabel("Email")
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .modifier(InputBackground())
                if !model.draft.emailIsValid {
                    Text("That doesn't look like a valid email.")
                        .font(.system(size: 11)).foregroundStyle(.red)
                }
            }
        }
    }

    private var screenshotField: some View {
        fieldContainer(title: "Screenshots") {
            VStack(alignment: .leading, spacing: 8) {
                if !model.draft.screenshots.isEmpty { thumbnails }
                HStack(spacing: 8) {
                    Button { pickScreenshots() } label: {
                        Label("Choose Image…", systemImage: "camera")
                    }
                    .disabled(!model.canAddScreenshots)
                    if model.isLoadingScreenshots {
                        ProgressView().controlSize(.small).accessibilityLabel("Loading images")
                    }
                }
                if let notice = model.attachmentNotice {
                    Text(notice).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var thumbnails: some View {
        HStack(spacing: 8) {
            ForEach(model.draft.screenshots) { shot in
                // Every attachment shows, so every one can be removed.
                thumbnail(of: shot)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel(shot.fileName)
                    .overlay(alignment: .topTrailing) {
                        Button { model.removeScreenshot(shot.id) } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.white, .black.opacity(0.65))
                        }
                        .buttonStyle(.plain).padding(2)
                        .help("Remove \(shot.fileName)")
                        .accessibilityLabel("Remove \(shot.fileName)")
                    }
            }
        }
    }

    @ViewBuilder private func thumbnail(of shot: PendingScreenshot) -> some View {
        if let image = shot.thumbnail {
            Image(decorative: image, scale: 2).resizable().scaledToFill()
        } else {
            Image(systemName: "photo").foregroundStyle(.secondary)
        }
    }

    // MARK: Send

    private var sendSection: some View {
        HStack(spacing: 12) {
            Text("Sent through [Usero](https://usero.io)").foregroundStyle(.secondary)
            Spacer()
            statusBanner
                .onChange(of: model.phase) { announce(model.phase) }
            Button { Task { await model.send() } } label: {
                HStack(spacing: 6) {
                    if model.phase == .sending { ProgressView().controlSize(.small) }
                    Text(model.phase == .sending ? "Sending…" : "Send Feedback")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(!model.canSend)
        }
        .font(.macSubheadline)
    }

    /// Read out by VoiceOver, which wouldn't otherwise notice the banner change.
    private func announce(_ phase: FeedbackViewModel.Phase) {
        switch phase {
        case .success: AccessibilityNotification.Announcement("Thanks for the feedback!").post()
        case .failed(let message): AccessibilityNotification.Announcement(message).post()
        case .idle, .sending: break
        }
    }

    @ViewBuilder private var statusBanner: some View {
        switch model.phase {
        case .success:
            Label("Thanks for the feedback!", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        case .idle where !model.draft.isSendable:
            Text("Add a rating or a comment.").foregroundStyle(.secondary)
        case .idle, .sending:
            EmptyView()
        }
    }

    // MARK: Helpers

    private func fieldContainer(title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            content()
        }
    }

    private func pickScreenshots() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .gif, .heic, .heif, .tiff]
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { await model.attachScreenshots(from: urls) }
    }
}

/// Rounded input background matching the mockup's text fields. Plain-style fields
/// have no focus ring of their own, so this draws one.
private struct InputBackground: ViewModifier {
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .strokeBorder(
                    isFocused ? Color.accentColor : Color(nsColor: .separatorColor),
                    lineWidth: isFocused ? 2 : 1
                ))
    }
}

#if DEBUG
#Preview("Feedback") { SettingsCanvas(.feedback) }
#Preview("Empty draft") { SettingsCanvas(.feedback, populated: false) }
#endif
