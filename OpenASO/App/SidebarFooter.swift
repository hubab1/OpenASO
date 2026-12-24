import SwiftUI

struct SidebarFooter: View {
    let trackedApps: [TrackedApp]
    let addApp: () -> Void
    let openMCPServer: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            SidebarActivityView(trackedApps: trackedApps)

            Button(action: addApp) {
                HStack {
                    Text("Add App")
                    Spacer()
                    Image(systemName: "plus")
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(NSColor.controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.secondary.opacity(0.15))
            )

            VStack(spacing: 2) {
                SidebarFirstStepsButton()
                SidebarPageButton(title: "Keyword Research", systemImage: "lightbulb", page: .keywordResearch)
                SidebarPageButton(title: "Apple Ads", systemImage: "megaphone", page: .appleAds)
                SidebarMCPServerButton(action: openMCPServer)

                SettingsLink {
                    SidebarRow(title: "Settings", systemImage: "gearshape")
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .followsDailyRefresh()
    }
}

/// Apps lead back from the other pages. Without any, this row does.
private struct SidebarFirstStepsButton: View {
    @Environment(MainNavigation.self) private var navigation

    var body: some View {
        if navigation.appCount == 0, navigation.page != .app {
            SidebarPageButton(title: "First Steps", systemImage: "list.number", page: .app)
        }
    }
}

private struct SidebarPageButton: View {
    @Environment(MainNavigation.self) private var navigation

    let title: String
    let systemImage: String
    let page: MainNavigation.Page

    var body: some View {
        let isOpen = navigation.page == page

        Button {
            navigation.open(page)
        } label: {
            SidebarRow(title: title, systemImage: systemImage, isOpen: isOpen)
        }
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

private struct SidebarMCPServerButton: View {
    @Environment(AppServices.self) private var services

    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SidebarRow(title: "MCP Server", systemImage: "point.3.connected.trianglepath.dotted") {
                MCPServerStateAccessory(state: services.mcpServerController.state)
            }
        }
        .help(helpText)
    }

    private var helpText: String {
        let state = services.mcpServerController.state
        if let failure = state.failure { return failure.message }
        return state.isRunning ? state.title : "Connect Codex, Claude and other AI assistants"
    }
}

/// Marks only an HTTP server that runs or failed. Most assistants don't need it, so "off" is nothing to worry about.
private struct MCPServerStateAccessory: View {
    let state: OpenASOMCPServerController.State

    var body: some View {
        switch state {
        case .running:
            mark("circle.fill", style: .positive)
        case .failed:
            mark("exclamationmark.triangle.fill", style: .negative)
        case .stopped, .starting, .stopping:
            EmptyView()
        }
    }

    private func mark(_ systemImage: String, style: StatusStyle) -> some View {
        Image(systemName: systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(style)
            .frame(width: 16, height: 16)
            .accessibilityLabel(state.title)
    }
}
