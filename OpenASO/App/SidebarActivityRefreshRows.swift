import SwiftUI

struct SidebarPendingAppRefreshesRow: View {
    let appCount: Int

    var body: some View {
        if appCount > 0 {
            HStack(spacing: 8) {
                Image(systemName: "clock")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12)

                Text("Queued app refreshes")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 6)

                Text("\(appCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct SidebarPendingKeywordAdditionsRow: View {
    let trackCount: Int

    var body: some View {
        if trackCount > 0 {
            HStack(spacing: 8) {
                Image(systemName: "clock")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12)

                Text("Queued keyword tracks")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 6)

                Text("\(trackCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct SidebarRefreshProgressRow: View {
    let title: String
    let progress: AppRefreshStepProgress

    var body: some View {
        if progress.isVisible {
            HStack(spacing: 8) {
                Image(systemName: statusImageName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(statusColor)
                    .frame(width: 12)

                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 6)

                Text(summary)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(progress.failureCount > 0 ? .orange : .secondary)
            }
        }
    }

    private var summary: String {
        guard progress.total > 0 else {
            return progress.status.title
        }
        if progress.failureCount > 0 {
            return "\(progress.completed)/\(progress.total) \(progress.failureCount) failed"
        }
        return "\(progress.completed)/\(progress.total)"
    }

    private var statusImageName: String {
        switch progress.status {
        case .pending:
            return "circle"
        case .running:
            return "arrow.triangle.2.circlepath"
        case .completed:
            return "checkmark.circle.fill"
        case .skipped:
            return "minus.circle"
        case .failed:
            return "exclamationmark.circle.fill"
        }
    }

    private var statusColor: Color {
        switch progress.status {
        case .pending, .skipped:
            return .secondary
        case .running:
            return .accentColor
        case .completed:
            return .green
        case .failed:
            return .orange
        }
    }
}
