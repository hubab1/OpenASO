import SwiftUI

/// The App Store screenshots of one app, side by side.
struct KeywordRankingScreenshotsCell: View {
    static let pictureHeight: CGFloat = 160

    let row: KeywordRankingTableRow
    let platform: AppPlatform
    let isRefreshing: Bool
    let perform: (KeywordRankingCellAction) -> Void

    var body: some View {
        Group {
            if let screenshots = row.screenshots {
                if screenshots.isEmpty {
                    MissingScreenshots(hasPageDetails: row.hasPageDetails, isRefreshing: isRefreshing) {
                        perform(.loadScreenshots(row))
                    }
                } else {
                    strip(ScreenshotDeviceGroup.groups(from: screenshots, startingWith: platform))
                }
            } else {
                DelayedProgressView(title: "Loading screenshots")
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func strip(_ groups: [ScreenshotDeviceGroup]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                ForEach(groups) { group in
                    ForEach(Array(group.screenshots.enumerated()), id: \.element.id) { index, screenshot in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(index == 0 ? "\(group.displayName) (\(group.screenshots.count))" : " ")
                                .captionText()
                                .fixedSize()
                                .accessibilityHidden(true)
                            ScreenshotButton(
                                screenshot: screenshot,
                                name: ScreenshotName(row.name, group: group, index: index),
                                open: { perform(.openScreenshot(screenshot, row)) }
                            )
                        }
                    }
                }
            }
            .frame(height: Self.pictureHeight + 20)
        }
        .scrollIndicators(.never)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Screenshots of \(row.name)")
    }
}

/// How a picture is called, for VoiceOver and as the name of its file.
struct ScreenshotName {
    let label: String
    let fileName: String

    init(_ appName: String, group: ScreenshotDeviceGroup, index: Int) {
        label = "\(group.displayName) screenshot \(index + 1) of \(group.screenshots.count)"
        fileName = "\(appName), \(group.displayName) \(index + 1)"
    }
}

private struct MissingScreenshots: View {
    let hasPageDetails: Bool
    let isRefreshing: Bool
    let load: () -> Void

    var body: some View {
        if isRefreshing {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading screenshots").captionText()
            }
        } else if hasPageDetails {
            Text("The App Store shows no screenshots of this app in this country.").captionText()
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("The screenshots of this app are not loaded yet.").captionText()
                Button("Load Screenshots", action: load)
                    .controlSize(.small)
            }
        }
    }
}

private struct ScreenshotButton: View {
    let screenshot: AppStoreScreenshotDisplayValue
    let name: ScreenshotName
    let open: () -> Void

    @Environment(\.displayScale) private var displayScale
    @State private var picture: CGImage?
    @State private var hasFailed = false
    @State private var tryCount = 0

    var body: some View {
        Button {
            if hasFailed { tryCount += 1 } else { open() }
        } label: {
            content
                .frame(width: width, height: KeywordRankingScreenshotsCell.pictureHeight)
                .background(.quaternary.opacity(0.5))
                .clipShape(.rect(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(.separator)
                }
                .contentShape(.rect(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help(hasFailed ? "The picture could not be loaded. Click to try again." : "Open the picture in full size")
        .accessibilityLabel(name.label)
        .task(id: "\(tryCount) \(screenshot.urlString)") {
            hasFailed = false
            picture = nil
            do {
                picture = try await AppStoreScreenshotStore.shared.thumbnail(
                    for: screenshot, named: name.fileName,
                    pixelHeight: Int(KeywordRankingScreenshotsCell.pictureHeight * displayScale)
                )
            } catch {
                hasFailed = !Task.isCancelled
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let picture {
            Image(decorative: picture, scale: displayScale).resizable().scaledToFit()
        } else if hasFailed {
            Image(systemName: "arrow.clockwise").foregroundStyle(.secondary)
        } else {
            Color.clear
        }
    }

    private var width: CGFloat {
        KeywordRankingScreenshotsCell.pictureHeight * min(max(screenshot.aspectRatio, 0.4), 16 / 9)
    }
}
