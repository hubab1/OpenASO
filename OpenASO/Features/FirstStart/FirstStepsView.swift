import AppKit
import SwiftUI

/// Leads to the first ranks in three steps. The main window shows it while there is no app, the Keywords page while
/// its app has no keywords.
struct FirstStepsView: View {
    @Environment(AppServices.self) private var services
    @Environment(MainNavigation.self) private var navigation
    @Environment(\.openSettings) private var openSettings

    private let app: AppDetailRefreshAppSnapshot?
    private let active: FirstStep
    private let perform: () -> Void

    /// While there is no app.
    init(addApp: @escaping () -> Void) {
        app = nil
        active = .findApp
        perform = addApp
    }

    /// While the app has no keywords.
    init(app: AppDetailRefreshAppSnapshot, addKeywords: @escaping () -> Void) {
        self.app = app
        active = .addKeywords
        perform = addKeywords
    }

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                page(isCompact: false)
                page(isCompact: true)
                page(isCompact: true, showsIcon: false)
                ScrollView {
                    // Without the full width, everything wider than the title is cut off.
                    page(isCompact: true, showsIcon: false)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            FirstStartNotesView()
                .frame(width: FirstStepsLayout.width, alignment: .leading)
                .padding(.vertical, 20)
        }
        .frame(minWidth: 480, minHeight: 386)
        // After the last app was deleted, "Undo" appears above the notes.
        .undoBarInset(48)
        .background { FirstStepsBackground() }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }

    private func page(isCompact: Bool, showsIcon: Bool = true) -> some View {
        VStack(spacing: isCompact ? 18 : 40) {
            FirstStepsTitle(
                isFirstApp: app == nil || navigation.appCount == 1,
                isCompact: isCompact,
                showsIcon: showsIcon
            )

            VStack(alignment: .leading, spacing: isCompact ? 12 : 24) {
                FirstStepRow(step: .findApp, active: active) {
                    if let app {
                        HStack(spacing: 6) {
                            AppIconView(appStoreID: app.appStoreID, size: 18, cornerRadius: 4)
                            Text(app.name)
                        }
                        .foregroundStyle(.caption)
                    } else {
                        FirstStepAction(
                            text: "Search by name or paste an App Store link.",
                            button: "Add App",
                            systemImage: "plus",
                            perform: perform
                        )
                    }
                }

                FirstStepRow(step: .addKeywords, active: active) {
                    if active == .addKeywords {
                        FirstStepAction(
                            text: "Words people type to find apps like yours.",
                            button: "Add Keywords",
                            systemImage: "plus",
                            perform: perform
                        )
                    }
                }

                FirstStepRow(step: .seeRanks, active: active) {}

                hint
                    .padding(.top, isCompact ? 2 : 15)
            }
            .frame(width: FirstStepsLayout.width, alignment: .leading)
            // The title stays in its place while the steps below it get longer or shorter.
            .frame(minHeight: isCompact ? nil : 310, alignment: .top)
        }
        .padding(.top, isCompact ? 8 : 40)
        .padding(.bottom, isCompact ? 8 : 0)
    }

    @ViewBuilder
    private var hint: some View {
        if app == nil {
            FirstStepsHint(text: "Not in the App Store yet?", button: "Research Keywords") {
                navigation.open(.keywordResearch)
            }
        } else if !services.hasAppleAdsPopularityConnection {
            FirstStepsHint(text: "Connect Apple Ads to see popularity.", button: "Connect…") {
                services.settingsStore.requestSettingsFocus(.appleAds)
                openSettings()
            }
        }
    }
}

/// The steps and the notes below them share one column of symbols and one of texts. Long notes are wider.
enum FirstStepsLayout {
    static let width: CGFloat = 312
    static let iconWidth: CGFloat = 24
    static let spacing: CGFloat = 14
}

private struct FirstStepsTitle: View {
    let isFirstApp: Bool
    let isCompact: Bool
    let showsIcon: Bool

    var body: some View {
        VStack(spacing: 0) {
            if showsIcon {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: isCompact ? 48 : 82, height: isCompact ? 48 : 82)
                    .shadow(color: .accentColor.opacity(0.25), radius: 16, y: 6)
                    .padding(.bottom, isCompact ? 6 : 20)
                    .accessibilityHidden(true)
            }
            Text(isFirstApp ? "Track your first app" : "Track this app")
                .font((isCompact ? Font.title : .largeTitle).bold())
                .accessibilityAddTraits(.isHeader)
            Text("See where it ranks for your keywords, in every country.")
                .font(isCompact ? .body : .title3)
                .foregroundStyle(.caption)
                .padding(.top, isCompact ? 4 : 10)
        }
        .multilineTextAlignment(.center)
    }
}

/// A tick or a number, the name of the step, and below it what the step needs or has.
private struct FirstStepRow<Content: View>: View {
    let step: FirstStep
    let active: FirstStep
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: FirstStepsLayout.spacing) {
                Image(systemName: symbol)
                    .font(.system(size: 24))
                    // The number is white in dark mode, too, like the text of the purple button.
                    .symbolRenderingMode(state == .active ? .palette : .monochrome)
                    .foregroundStyle(state == .active ? .white : color, color)
                    .frame(width: FirstStepsLayout.iconWidth)
                    .accessibilityHidden(true)
                Text(step.title)
                    .font(.title3)
                    .fontWeight(state == .active ? .semibold : .regular)
                    .foregroundStyle(state == .later ? Color.caption : .primary)
                    .accessibilityLabel(accessibilityLabel)
            }
            content
                .padding(.leading, FirstStepsLayout.iconWidth + FirstStepsLayout.spacing)
        }
    }

    private var state: FirstStep.State {
        step.state(whileDoing: active)
    }

    private var symbol: String {
        switch state {
        case .done: "checkmark.circle.fill"
        case .active: "\(step.rawValue).circle.fill"
        case .later: "\(step.rawValue).circle"
        }
    }

    private var color: Color {
        switch state {
        case .done: .positive
        case .active: .accentColor
        case .later: .caption
        }
    }

    private var accessibilityLabel: String {
        let name = "Step \(step.rawValue) of \(FirstStep.allCases.count), \(step.title)"
        return switch state {
        case .done: "\(name), done"
        case .active: "\(name), next"
        case .later: name
        }
    }
}

private extension FirstStep {
    var title: String {
        switch self {
        case .findApp: "Find your app"
        case .addKeywords: "Add keywords and countries"
        case .seeRanks: "See your ranks"
        }
    }
}

/// What the active step is about, and the one purple button of the page.
private struct FirstStepAction: View {
    let text: String
    let button: String
    let systemImage: String
    let perform: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(text)
                .foregroundStyle(.caption)
            Button(button, systemImage: systemImage, action: perform)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
    }
}

private struct FirstStepsHint: View {
    let text: String
    let button: String
    let perform: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(text)
                .foregroundStyle(.caption)
            Button(button, action: perform)
                .controlSize(.large)
        }
        .fixedSize()
    }
}

/// A light wash of the app's colour, from the top left to the bottom right.
private struct FirstStepsBackground: View {
    var body: some View {
        LinearGradient(
            stops: [
                Gradient.Stop(color: .accentColor.opacity(0.1), location: 0),
                Gradient.Stop(color: .accentColor.opacity(0), location: 0.45),
                Gradient.Stop(color: .pink.opacity(0), location: 0.6),
                Gradient.Stop(color: .pink.opacity(0.07), location: 1),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }
}

#Preview("First Steps") {
    FirstStepsView(addApp: {})
        .openASOPreviewEnvironment(OpenASOPreviewContainer { _ in })
        .frame(width: 760, height: 720)
}

#Preview("First Steps of an App") {
    FirstStepsView(
        app: AppDetailRefreshAppSnapshot(
            appStoreID: 6739429409, bundleID: nil, name: "Granola - AI Meeting Notes", subtitle: nil,
            sellerName: nil, defaultPlatform: .iphone
        ),
        addKeywords: {}
    )
    .openASOPreviewEnvironment(OpenASOPreviewContainer { _ in })
    .frame(width: 760, height: 720)
}
