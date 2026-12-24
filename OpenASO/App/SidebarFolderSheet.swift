import SwiftUI

struct NewFolderSheet: View {
    @Binding var folderName: String
    @Binding var selectedColorRaw: String

    let createAction: () -> Void
    let cancelAction: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("New Folder")
                .font(.title3)
                .fontWeight(.semibold)

            TextField("Folder Name", text: $folderName)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 12) {
                ForEach(SidebarFolderColor.allCases) { folderColor in
                    Button {
                        selectedColorRaw = folderColor.rawValue
                    } label: {
                        ZStack {
                            Circle()
                                .fill(folderColor.color)
                                .frame(width: 24, height: 24)

                            if selectedColorRaw == folderColor.rawValue {
                                Circle()
                                    .stroke(.primary, lineWidth: 2)
                                    .frame(width: 32, height: 32)
                            }
                        }
                        .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(folderColor.accessibilityName)
                    .help(folderColor.accessibilityName)
                }
            }

            HStack {
                Spacer()

                Button("Cancel", role: .cancel, action: cancelAction)

                Button("Create", action: createAction)
                    .keyboardShortcut(.defaultAction)
                    .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 340)
    }
}

enum SidebarFolderColor: String, CaseIterable, Identifiable {
    case blue
    case cyan
    case green
    case orange
    case pink

    static let defaultColor: SidebarFolderColor = .blue

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .blue:
            return .blue
        case .cyan:
            return .cyan
        case .green:
            return .green
        case .orange:
            return .orange
        case .pink:
            return .pink
        }
    }

    var accessibilityName: String {
        switch self {
        case .blue:
            return "Blue"
        case .cyan:
            return "Cyan"
        case .green:
            return "Green"
        case .orange:
            return "Orange"
        case .pink:
            return "Pink"
        }
    }

    static func color(for rawValue: String) -> Color {
        (SidebarFolderColor(rawValue: rawValue) ?? defaultColor).color
    }
}
