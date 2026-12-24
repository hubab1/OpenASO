import AppKit
import SwiftUI

struct PersistentStoreRecoveryView: View {
    let error: PersistentStoreError
    /// Opens the database again.
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(
                error.errorDescription ?? "Local Database Unavailable",
                systemImage: "externaldrive.badge.exclamationmark"
            )
        } description: {
            VStack {
                Text(
                    error.recoverySuggestion
                        ?? "No database files were removed. Copy the entire data folder before attempting recovery."
                )
                if !isInUse {
                    if let storeURL = error.storeURL {
                        Text(storeURL.path(percentEncoded: false))
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                            .accessibilityLabel("Database location")
                            .accessibilityValue(storeURL.path(percentEncoded: false))
                    }
                    Text("Restore a compatible backup or use a compatible version of OpenASO, then reopen the app.")
                }
            }
        } actions: {
            if isInUse {
                Button("Try Again", systemImage: "arrow.clockwise", action: retry)
                    .keyboardShortcut(.defaultAction)
            } else {
                if let storeURL = error.storeURL {
                    Button("Show Data Folder", systemImage: "folder") {
                        showDataFolder(containing: storeURL)
                    }
                }
                Button("Copy Diagnostics", systemImage: "doc.on.doc") {
                    copyDiagnostics()
                }
            }
        }
        .padding()
    }

    private var isInUse: Bool {
        if case .inUse = error { true } else { false }
    }

    private func showDataFolder(containing storeURL: URL) {
        if FileManager.default.fileExists(atPath: storeURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([storeURL])
        } else {
            NSWorkspace.shared.open(storeURL.deletingLastPathComponent())
        }
    }

    private func copyDiagnostics() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(error.diagnosticReport, forType: .string)
    }
}
