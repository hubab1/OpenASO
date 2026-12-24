import SwiftUI
import UniformTypeIdentifiers

extension View {
    /// Imports the keywords of a file that is dropped here.
    func keywordFileDrop() -> some View {
        modifier(KeywordFileDrop())
    }
}

/// Covers the keywords while a file is held above them.
struct KeywordFileDropHint: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .strokeBorder(.tint, lineWidth: 3)
            .background(.tint.opacity(0.08), in: .rect(cornerRadius: 8))
            .overlay {
                Label("Import Keywords", systemImage: "square.and.arrow.down")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.tint, in: .capsule)
            }
            .padding(4)
            .allowsHitTesting(false)
    }
}

private struct KeywordFileDrop: ViewModifier {
    @Environment(AppDetailTransfer.self) private var transfer: AppDetailTransfer?

    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isTargeted { KeywordFileDropHint() }
            }
            .onDrop(of: [.fileURL], delegate: Delegate(isTargeted: $isTargeted) { url in
                transfer?.importFile(at: url)
            } canImport: {
                transfer?.canImportFile == true
            })
    }

    private struct Delegate: DropDelegate {
        @Binding var isTargeted: Bool
        let importFile: (URL) -> Void
        let canImport: () -> Bool

        /// The dragged file is read from the pasteboard of the drag, because
        /// `DropInfo` only gives it once it is dropped. Other files are refused then.
        private var file: URL? {
            let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
            let urls = NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self], options: options) as? [URL]
            guard let urls, urls.count == 1 else { return nil }
            return urls.first.flatMap { KeywordFile.canRead($0) ? $0 : nil }
        }

        func validateDrop(info: DropInfo) -> Bool { canImport() && file != nil }

        func dropEntered(info: DropInfo) { isTargeted = true }

        func dropExited(info: DropInfo) { isTargeted = false }

        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }

        func performDrop(info: DropInfo) -> Bool {
            isTargeted = false
            guard let file else { return false }
            importFile(file)
            return true
        }
    }
}

extension KeywordFile {
    /// Files with one of these types can hold keywords.
    static let contentTypes: [UTType] = [.commaSeparatedText, .tabSeparatedText, .plainText]

    static func canRead(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type == .plainText || contentTypes.prefix(2).contains { type.conforms(to: $0) }
    }
}
