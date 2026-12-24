import SwiftUI

/// Makes a folder, or changes the name and the colour of one.
struct SidebarFolderSheet: View {
    @Environment(\.dismiss) private var dismiss

    /// Nil for a new folder.
    let folder: AppFolder?
    /// The names of the other folders.
    let takenNames: [String]
    let save: (SidebarFolderDraft) -> Void

    @State private var draft: SidebarFolderDraft

    init(folder: AppFolder?, otherFolders: [AppFolder], save: @escaping (SidebarFolderDraft) -> Void) {
        self.folder = folder
        takenNames = otherFolders.map(\.name)
        self.save = save
        _draft = State(initialValue: SidebarFolderDraft(
            name: folder?.name ?? "",
            color: folder.flatMap { SidebarFolderColor(rawValue: $0.colorRaw) } ?? .defaultColor
        ))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SheetHeader(folder == nil ? "New Folder" : "Edit Folder")

            FormField("Name", error: draft.nameProblem(takenNames: takenNames)) {
                TextField("Name", text: $draft.name, prompt: Text("Competitors"))
            }

            FormField("Color") {
                SidebarFolderColorPicker(selection: $draft.color)
            }

            SheetFooter {
                CancelButton()
                Button(folder == nil ? "Create" : "Save") {
                    save(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(!draft.canBeSaved(takenNames: takenNames))
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}

struct SidebarFolderDraft: Equatable {
    var name: String
    var color: SidebarFolderColor

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func nameProblem(takenNames: [String]) -> String? {
        let isTaken = takenNames.contains { $0.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame }
        return isTaken ? "There is already a folder “\(trimmedName)”. Choose another name." : nil
    }

    func canBeSaved(takenNames: [String]) -> Bool {
        !trimmedName.isEmpty && nameProblem(takenNames: takenNames) == nil
    }
}

/// The colours as one stop for the Tab key. The arrow keys choose one.
private struct SidebarFolderColorPicker: View {
    @Binding var selection: SidebarFolderColor

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            ForEach(SidebarFolderColor.allCases) { color in
                Button {
                    selection = color
                } label: {
                    Circle()
                        .fill(color.color)
                        .frame(width: 22, height: 22)
                        .overlay {
                            if selection == color {
                                Circle()
                                    .strokeBorder(.primary, lineWidth: 2)
                                    .frame(width: 32, height: 32)
                            }
                        }
                        .frame(width: 36, height: 36)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityLabel(color.name)
                .accessibilityAddTraits(selection == color ? .isSelected : [])
                .help(color.name)
            }
        }
        .padding(2)
        .focusable(interactions: .edit)
        .focused($isFocused)
        .focusEffectDisabled()
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 2)
            }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            selection = selection.next(press.key == .rightArrow ? 1 : -1)
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Color")
    }
}

enum SidebarFolderColor: String, CaseIterable, Identifiable {
    case blue, cyan, green, orange, pink

    static let defaultColor: SidebarFolderColor = .blue

    var id: String { rawValue }

    var name: String { rawValue.capitalized }

    var color: Color {
        switch self {
        case .blue: .blue
        case .cyan: .cyan
        case .green: .green
        case .orange: .orange
        case .pink: .pink
        }
    }

    /// The colour some places further. It stops at the ends.
    func next(_ distance: Int) -> SidebarFolderColor {
        let all = Self.allCases
        let index = (all.firstIndex(of: self) ?? 0) + distance
        return all[min(max(index, 0), all.count - 1)]
    }

    static func color(for rawValue: String) -> Color {
        (SidebarFolderColor(rawValue: rawValue) ?? defaultColor).color
    }
}
