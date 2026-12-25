import SwiftUI

/// Shows what the import of a file will do, before anything is saved.
struct KeywordImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppServices.self) private var services

    @Bindable var model: KeywordImportModel
    let chooseOtherFile: () -> Void
    let finish: (KeywordImportRecord) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader("Import Keywords", subtitle: model.fileURL.lastPathComponent)

            switch model.phase {
            case .reading:
                DelayedProgressView(title: "Reading the file…")
                    .frame(maxWidth: .infinity, minHeight: 120)
            case .unreadable(let error):
                KeywordImportFailure(error: error)
            case .ready, .saving, .cancelling, .finished:
                KeywordImportScroller {
                    KeywordImportContent(model: model)
                        .disabled(model.phase != .ready)
                }
            }

            footer
        }
        .padding(20)
        .frame(width: 520)
        .task(id: model.choices) { await model.prepare() }
        .interactiveDismissDisabled(model.phase == .saving || model.phase == .cancelling)
        .onChange(of: model.phase) { _, phase in
            switch phase {
            case .finished: dismiss()
            case .unreadable: services.analyticsService.capture(.csvImported(rowCount: 0, result: "failure"))
            default: break
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch model.phase {
        case .unreadable:
            SheetFooter {
                CloseButton()
                Button("Choose Another File…", action: chooseOtherFile)
                    .keyboardShortcut(.defaultAction)
            } leading: {
                KeywordExampleFileButton()
            }
        case .ready where model.plan != nil && model.plan?.actionTitle == nil && !model.needsCountries:
            SheetFooter {
                Button("Choose Another File…", action: chooseOtherFile)
                CloseButton()
            }
        case .reading, .ready, .saving, .cancelling, .finished:
            SheetFooter {
                if model.phase == .saving || model.phase == .cancelling {
                    Button("Cancel", role: .cancel) { model.cancelSaving() }
                        .keyboardShortcut(.cancelAction)
                        .disabled(model.phase == .cancelling)
                } else {
                    CancelButton()
                }
                Button(model.plan?.actionTitle ?? "Import Keywords") { model.save(finish: finish) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canSave)
            } leading: {
                KeywordImportProgress(model: model)
            }
        }
    }
}

private struct KeywordImportProgress: View {
    let model: KeywordImportModel

    var body: some View {
        switch model.phase {
        case .saving where (model.plan?.newKeywordCount ?? 0) > 0:
            let total = model.plan?.newKeywordCount ?? 0
            HStack(spacing: 8) {
                ProgressView(value: Double(model.savedCount), total: Double(total))
                    .frame(width: 90)
                    .accessibilityLabel("Import")
                Text("\(model.savedCount.formatted()) of \(total.formatted())")
                    .captionText()
                    .monospacedDigit()
                    .fixedSize()
            }
        case .saving, .cancelling:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(model.phase == .cancelling ? "Cancelling…" : "Saving…").captionText()
            }
        default:
            EmptyView()
        }
    }
}

/// The file has no keywords that OpenASO finds.
private struct KeywordImportFailure: View {
    let error: ErrorText

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MessageRow(error: error)
            Text("""
                A column Country is optional. Without it, you choose the countries before the import. A file with one \
                keyword in each line works, too.
                """)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Content

/// As high as its content, until that no longer fits into a small window.
private struct KeywordImportScroller<Content: View>: View {
    @ViewBuilder let content: Content

    @State private var contentHeight: CGFloat = 200

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                // The edge of the boxes lies half outside of them.
                .padding(.horizontal, 1)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(contentHeight, 500))
    }
}

private struct KeywordImportContent: View {
    @Environment(AppServices.self) private var services

    @Bindable var model: KeywordImportModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let error = model.error {
                MessageRow(error: error)
            }

            if model.needsCountries, model.choices.countries.isEmpty {
                let count = model.file?.keywords.count ?? 0
                KeywordImportSummary(
                    title: "This file has \(DisplayText.count(count, "keyword")) and no countries.",
                    details: "Choose the countries in which you want to track \(count == 1 ? "it" : "them")."
                )
            } else if let plan = model.plan, plan.keywordCount > 0 {
                KeywordImportSummary(title: plan.title, details: plan.details.joined(separator: " "))
            }

            if model.needsDevice {
                HStack(spacing: 10) {
                    Text("Device")
                    DevicePicker(selection: $model.choices.platform)
                }
            }

            if model.needsCountries {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Countries").fontWeight(.medium)
                    CountryChecklist(
                        selection: $model.choices.countries,
                        counts: CountryCounts(
                            title: "Keywords",
                            values: services.keywordWorkspaces.workspace(for: model.app.appStoreID).countryCounts
                        )
                    )
                        .frame(height: 220)
                }
            }

            if let plan = model.plan {
                if !plan.namedApps.isEmpty {
                    KeywordImportApps(apps: plan.namedApps, openAppID: model.app.appStoreID)
                }
                if let changedNotesText = plan.changedNotesText {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(changedNotesText)
                            .fontWeight(.medium)
                            .accessibilityHidden(true)
                        Picker(changedNotesText, selection: $model.updatesNotes) {
                            Text("Keep Current Notes").tag(false)
                            Text("Update Notes").tag(true)
                        }
                        .pickerStyle(.radioGroup)
                        .labelsHidden()
                    }
                }
            }

            if !model.skippedRows.isEmpty {
                KeywordImportSkippedRows(rows: model.skippedRows)
            }
        }
    }
}

private struct KeywordImportSummary: View {
    let title: String
    let details: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            if !details.isEmpty {
                Text(details).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

private struct KeywordImportApps: View {
    let apps: [KeywordImportPlan.App]
    let openAppID: Int64

    var body: some View {
        KeywordImportList(name: "Apps", count: apps.count, rowHeight: 40) {
            ForEach(apps) { app in
                HStack(spacing: 10) {
                    AppIconView(appStoreID: app.id, size: 28, cornerRadius: 6)
                        .accessibilityHidden(true)
                    Text(app.name)
                        .lineLimit(1)
                        .help(app.name)
                    if app.id == openAppID {
                        AppTag.thisApp
                    } else if !app.isTracked {
                        Text("will be added").captionText()
                    }
                    Spacer(minLength: 8)
                    Text(DisplayText.count(app.keywordCount, "keyword"))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .frame(height: 40)
                .padding(.horizontal, 10)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct KeywordImportSkippedRows: View {
    let rows: [KeywordFile.SkippedRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(rows.count == 1
                    ? "1 row can't be imported."
                    : "\(rows.count.formatted()) rows can't be imported.")
                    .fontWeight(.medium)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.attention)
            }
            KeywordImportList(name: "Skipped Rows", count: rows.count, rowHeight: 24) {
                ForEach(rows, id: \.number) { row in
                    Text(row.text)
                        .lineLimit(1)
                        .textSelection(.enabled)
                        .frame(height: 24)
                        .padding(.horizontal, 10)
                }
            }
        }
    }
}

/// A box as high as its rows, which scrolls when there are many.
private struct KeywordImportList<Rows: View>: View {
    let name: String
    let count: Int
    let rowHeight: CGFloat
    @ViewBuilder let rows: Rows

    private static var maxHeight: CGFloat { 140 }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) { rows }
                .accessibilityLabel(name)
                .padding(.vertical, 4)
        }
        .frame(height: min(CGFloat(count) * rowHeight + 8, Self.maxHeight))
        .inputBox()
    }
}

// MARK: - Example

/// Saves a small file that shows how the columns have to look.
private struct KeywordExampleFileButton: View {
    static let csv = """
        Keyword,Country,Device,Note
        meeting notes,United States,iPhone,
        voice recorder,Germany,iPad,for the next release
        """ + "\n"

    @State private var isSaving = false
    @State private var error: ErrorText?

    var body: some View {
        Button("Save Example…") { isSaving = true }
            .buttonStyle(.link)
            .fileExporter(
                isPresented: $isSaving,
                document: CSVDocument(text: Self.csv),
                contentType: .commaSeparatedText,
                defaultFilename: "keywords-example.csv"
            ) { result in
                if case .failure(let error) = result { self.error = ErrorText(error) }
            }
            .alert(
                "The example could not be saved",
                isPresented: Binding { error != nil } set: { if !$0 { error = nil } }
            ) {
                Button("OK") {}
            } message: {
                Text(error?.message ?? "")
            }
    }
}
