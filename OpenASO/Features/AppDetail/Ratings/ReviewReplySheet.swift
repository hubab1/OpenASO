import SwiftUI

/// Answers a review, or changes the answer it has. The review stays readable above the field.
struct ReviewReplySheet: View {
    let review: AppStoreReviewValue
    let showsTranslation: Bool
    let send: (String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var reply: ReviewReplyText
    @State private var failure: AppStoreConnectFailure?
    @State private var isSending = false
    @State private var asksBeforeClosing = false
    @FocusState private var isEditing: Bool

    init(review: AppStoreReviewValue, showsTranslation: Bool, send: @escaping (String) async throws -> Void) {
        self.review = review
        self.showsTranslation = showsTranslation
        self.send = send
        _reply = State(initialValue: ReviewReplyText(
            sentText: review.reply, wasRemoved: review.replyState == .removed
        ))
    }

    private var isNew: Bool { !review.isAnswered }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(isNew ? "Reply to Review" : "Edit Reply")

            ReviewQuote(review: review, showsTranslation: showsTranslation)

            VStack(alignment: .leading, spacing: 6) {
                TextBox("Reply", prompt: "Write your reply", text: $reply.text)
                    .focused($isEditing)
                    .frame(height: 160)
                    .disabled(isSending)
                Text("Your reply is public on the App Store. It can take up to 24 hours to appear.")
                    .captionText()
                if let countText = reply.countText {
                    Text(countText)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(reply.isTooLong ? .negative : .caption)
                }
            }

            if let failure {
                AppStoreConnectFailureRow(failure: failure) { Task { await submit() } }
            }

            SheetFooter {
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSending)
                Button(sendTitle) { Task { await submit() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!reply.canBeSent || isSending)
            }
            .background {
                // Return starts a new line in the text box.
                Button(sendTitle) { Task { await submit() } }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!reply.canBeSent || isSending)
                    .hidden()
            }
        }
        .padding(20)
        .frame(width: 560)
        .interactiveDismissDisabled()
        .onAppear { isEditing = true }
        .confirmationDialog(isNew ? "Discard your reply?" : "Discard your changes?", isPresented: $asksBeforeClosing) {
            Button(isNew ? "Discard Reply" : "Discard Changes", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text(isNew ? "The text you wrote will be lost." : "The reply on the App Store stays as it is.")
        }
    }

    private var sendTitle: String {
        if isSending { return "Sending…" }
        return isNew ? "Send Reply" : "Update Reply"
    }

    private func cancel() {
        if reply.hasChanges {
            asksBeforeClosing = true
        } else {
            dismiss()
        }
    }

    private func submit() async {
        guard reply.canBeSent, !isSending else { return }
        isSending = true
        failure = nil
        do {
            try await send(reply.text)
            AccessibilityNotification.Announcement("Reply sent").post()
            dismiss()
        } catch {
            failure = AppStoreConnectFailure(error)
            isSending = false
            isEditing = true
        }
    }
}

/// The review that gets the answer. A long one scrolls.
private struct ReviewQuote: View {
    let review: AppStoreReviewValue
    let showsTranslation: Bool

    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ReviewHeader(review: review, showsTranslation: showsTranslation)
                ReviewText(review: review, showsTranslation: showsTranslation)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        // Shows that there is more to read.
        .scrollIndicatorsFlash(onAppear: true)
        .frame(height: min(contentHeight, 210))
        .background(.quinary, in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Review")
    }
}
