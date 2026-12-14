import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The "Feedback" preferences tab: a 1–4 face rating, comment, email, and
/// screenshot attachments, submitted to Usero. View shell — excluded from the
/// coverage gate; logic lives in `FeedbackViewModel` / `Feedback*` types.
struct FeedbackSettingsView: View {
    @ObservedObject var model: FeedbackViewModel

    var body: some View {
        SettingsPage {
            Group {
                ratingSection
                tellUsMoreSection
            }
            .disabled(!model.canEdit)
            sendSection
            footer
        }
    }

    // MARK: Rating

    private var ratingSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroupLabel(text: "Your Rating")
            SettingsGroup {
                VStack(alignment: .leading, spacing: 10) {
                    Text("How would you rate Open Caffeine?").font(.system(size: 13))
                    FaceRatingRow(selection: model.draft.rating, onSelect: model.selectRating)
                        .padding(.leading, -5)  // lines the first face up with the text
                    Text("Click a face, from 1 (poor) to 4 (great).")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
        }
    }

    // MARK: Tell us more

    private var tellUsMoreSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroupLabel(text: "Tell Us More")
            SettingsGroup {
                VStack(spacing: 0) {
                    commentField
                    Divider().padding(.horizontal, 14)
                    emailField
                    Divider().padding(.horizontal, 14)
                    screenshotField
                }
            }
        }
    }

    private var commentField: some View {
        fieldContainer(title: "Comment", caption: "Optional") {
            TextField("Comment", text: $model.draft.comment,
                      prompt: Text("What's working well? What would you change?"), axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(3...6)
                .accessibilityLabel("Comment")
                .modifier(InputBackground())
        }
    }

    private var emailField: some View {
        fieldContainer(title: "Email", caption: "Optional — so we can reply.") {
            VStack(alignment: .leading, spacing: 4) {
                // Verbatim: a plain string literal turns the address into a blue link.
                TextField("Email", text: $model.draft.email, prompt: Text(verbatim: "you@example.com"))
                    .textContentType(.emailAddress)
                    .accessibilityLabel("Email")
                    .textFieldStyle(.plain)
                    .modifier(InputBackground())
                if !model.draft.emailIsValid {
                    Text("That doesn't look like a valid email.")
                        .font(.system(size: 11)).foregroundStyle(.red)
                }
            }
        }
    }

    private var screenshotField: some View {
        fieldContainer(title: "Screenshot",
                       caption: "Optional — attach what you're looking at.") {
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
                Image(nsImage: NSImage(data: shot.data) ?? NSImage())
                    .resizable().scaledToFill()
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

    // MARK: Send + footer

    private var sendSection: some View {
        VStack(spacing: 8) {
            Button { Task { await model.send() } } label: {
                HStack(spacing: 6) {
                    if model.phase == .sending { ProgressView().controlSize(.small) }
                    Text(model.phase == .sending ? "Sending…" : "Send Feedback")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!model.canSend)
            statusBanner
        }
        .padding(.top, 18)
    }

    @ViewBuilder private var statusBanner: some View {
        switch model.phase {
        case .success:
            Label("Thanks for the feedback!", systemImage: "checkmark.circle.fill")
                .font(.system(size: 12)).foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12)).foregroundStyle(.red)
        case .idle where !model.draft.isSendable:
            Text("Add a rating or a comment to send feedback.")
                .font(.macSubheadline).foregroundStyle(.secondary)
        case .idle, .sending:
            EmptyView()
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Text("Powered by").font(.system(size: 11)).foregroundStyle(.secondary)
            Button("Usero") { openUsero() }
                .buttonStyle(.link)
                .font(.system(size: 11, weight: .medium))
        }
        .padding(.top, 16)
    }

    // MARK: Helpers

    private func fieldContainer<Content: View>(
        title: String, caption: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 13))
                Spacer()
                Text(caption).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            content()
        }
        .padding(14)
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

    private func openUsero() {
        if let url = URL(string: "https://usero.io") {
            NSWorkspace.shared.open(url)
        }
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
