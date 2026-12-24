import SwiftUI

/// What a person can do with a review.
struct ReviewCardActions {
    let translate: () -> Void
    /// Shows the review as it was written, or its translation again.
    let showOriginal: (Bool) -> Void
    let reply: () -> Void
}

struct ReviewCard: View {
    let review: AppStoreReviewValue
    let translation: ReviewTranslator.State?
    let appStoreConnectStatus: RatingsAppStoreConnectStatus
    let actions: ReviewCardActions

    /// Reviews from the public App Store cannot be answered.
    private var showsReply: Bool { review.ascReviewID != nil && appStoreConnectStatus.mayBeOwnApp }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                ReviewHeader(review: review, showsTranslation: translation == .translated)
                Menu("Review Actions", systemImage: "ellipsis") { menuItems }
                    .labelStyle(.iconOnly)
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .iconHitArea()
                    .fixedSize()
                    .help("Review Actions")
                    // Level with the title.
                    .padding(.top, -4)
            }

            ReviewText(review: review, showsTranslation: translation == .translated)

            if translation == .translated || translation == .original {
                HStack(spacing: 6) {
                    if translation == .translated {
                        Text(translationNote).captionText()
                    }
                    Button(translation == .translated ? "Show Original" : "Show Translation") {
                        actions.showOriginal(translation == .translated)
                    }
                    .buttonStyle(.link)
                    .font(.subheadline)
                }
            }

            if let reply = review.reply {
                ReviewReplyBox(review: review, reply: reply)
            }

            if case .failed(let error) = translation {
                MessageRow(error: error, action: .tryAgain(actions.translate))
            }

            if showsReply || translation == .offered || translation == .running {
                buttons
            }
        }
        .padding(EdgeInsets(top: 16, leading: 18, bottom: 16, trailing: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).strokeBorder(.separator)
        }
        .contextMenuAboveSelectableText { menuItems }
    }

    private var translationNote: String {
        review.languageName.map { "Translated from \($0)." } ?? "Translated."
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if showsReply {
                replyButton
            }
            if translation == .offered {
                Button("Translate", action: actions.translate)
            } else if translation == .running {
                ProgressView()
                Text("Translating…").captionText()
            }
        }
        .controlSize(.small)
    }

    private var replyButton: some View {
        Button(review.reply == nil ? "Reply…" : "Edit Reply…", action: actions.reply)
            .disabled(appStoreConnectStatus != .owned)
    }

    @ViewBuilder
    private var menuItems: some View {
        if showsReply {
            replyButton
        }
        switch translation {
        case .offered, .possible, .failed:
            Button("Translate", action: actions.translate)
        case .running:
            Button("Translate", action: actions.translate).disabled(true)
        case .translated:
            Button("Show Original") { actions.showOriginal(true) }
        case .original:
            Button("Show Translation") { actions.showOriginal(false) }
        case nil:
            EmptyView()
        }
        Button("Copy Review") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(
                review.copyText(showsTranslation: translation == .translated), forType: .string
            )
        }
    }
}

/// Title, stars, date, country and reviewer.
struct ReviewHeader: View {
    let review: AppStoreReviewValue
    let showsTranslation: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(review.title(showsTranslation: showsTranslation))
                    .font(.headline)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(DisplayText.day(review.reviewedAt))
                    .fixedSize()
                    .help(DisplayText.moment(review.reviewedAt))
            }

            // A narrow card has the country and the reviewer in a row of their own.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    rating
                    Spacer(minLength: 8)
                    originText
                }
                VStack(alignment: .leading, spacing: 5) {
                    rating
                    originText.fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var rating: some View {
        HStack(spacing: 8) {
            ReviewStarsRow(rating: review.rating)
            if let version = review.version, !version.isEmpty {
                Text("Version \(version)").captionText()
            }
        }
    }

    private var originText: some View {
        Text(origin)
            .foregroundStyle(.secondary)
            .accessibilityLabel(spokenOrigin)
    }

    private var origin: String {
        [review.country.map { "\($0.flagEmoji) \($0.name)" }, review.reviewerName].compactMap { $0 }.joined(separator: " · ")
    }

    private var spokenOrigin: String {
        [review.country?.name, review.reviewerName].compactMap { $0 }.joined(separator: ", ")
    }
}

/// The review itself, complete also when it is long.
struct ReviewText: View {
    let review: AppStoreReviewValue
    let showsTranslation: Bool

    var body: some View {
        let text = showsTranslation ? review.translatedContent ?? review.content : review.content
        if !text.isEmpty {
            Text(text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ReviewStarsRow: View {
    let rating: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { level in
                Image(systemName: level <= rating ? "star.fill" : "star")
            }
        }
        .foregroundStyle(.star)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(rating) out of 5 stars")
    }
}

/// The developer's answer, below the review.
private struct ReviewReplyBox: View {
    let review: AppStoreReviewValue
    let reply: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Label("Developer Response", systemImage: "arrowshape.turn.up.left.fill")
                    .font(.callout.weight(.semibold))
                Spacer(minLength: 0)
                if let date = review.developerResponseModifiedAt {
                    Text(DisplayText.day(date))
                        .captionText()
                        .help(DisplayText.moment(date))
                }
            }

            Text(reply)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            if let state = review.replyState {
                Text(state.text)
                    .font(.subheadline)
                    .foregroundStyle(state == .removed ? .attention : .caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quinary, in: .rect(cornerRadius: 8))
    }
}
