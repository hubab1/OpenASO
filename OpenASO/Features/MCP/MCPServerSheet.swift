import SwiftUI

/// Shows how to connect an AI assistant to OpenASO. Below it, for the few who need it, the HTTP server.
struct MCPServerSheet: View {
    private static let guideURL = URL(string: "https://openaso.thirdtechapps.com/docs/mcp/setup#if-it-does-not-connect")!
    private static let width: CGFloat = 680

    @Environment(AppServices.self) private var services
    @AppStorage("mcp.client", store: .openASOShared) private var client = MCPClient.codex
    @State private var showsServer = false
    @State private var scrollPosition = ScrollPosition()

    private let executablePath: String?
    private let home: URL

    /// - Parameters:
    ///   - executablePath: The program inside the app, `nil` if the app can't stay where it is.
    ///   - home: The folder with the settings files of the assistants.
    init(executablePath: String? = MCPAppLocation.executablePath, home: URL = .homeDirectory) {
        self.executablePath = executablePath
        self.home = home
    }

    private var controller: OpenASOMCPServerController { services.mcpServerController }
    private var settingsStore: AppSettingsStore { services.settingsStore }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                SheetHeader(
                    "Connect an AI Assistant",
                    subtitle: "OpenASO's MCP server lets it answer questions about your apps, keywords, ranks and reviews."
                )
                assistantPicker
            }
            .padding([.horizontal, .top], 24)
            .padding(.bottom, 12)

            ScrollingMiddle(width: Self.width, position: $scrollPosition) {
                VStack(alignment: .leading, spacing: 0) {
                    steps
                    Divider()
                        .padding(.top, 20)
                        .padding(.bottom, 10)
                    DisclosureGroup("Advanced: HTTP server", isExpanded: $showsServer) {
                        MCPHTTPServerView(client: client)
                    }
                    .disclosureGroupStyle(WholeLineDisclosureStyle())
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 10)
            }

            SheetFooter {
                CloseButton()
            } leading: {
                HStack(spacing: 4) {
                    Text("Not working?").captionText()
                    Link("Read the Guide", destination: Self.guideURL)
                        .buttonStyle(.link)
                        .font(.subheadline)
                }
            }
            .padding(.top, 10)
            .padding([.horizontal, .bottom], 24)
        }
        .frame(width: Self.width)
        .onAppear {
            // A running server can only be stopped there, and a failed one explains itself there.
            let state = services.mcpServerController.state
            showsServer = state.isRunning || state.failure != nil
        }
        .onChange(of: showsServer) {
            // In a small window it opens below the part that can be seen.
            if showsServer { scrollPosition.scrollTo(edge: .bottom) }
        }
    }

    @ViewBuilder
    private var steps: some View {
        if let setup = MCPClientSetup(client: client, executablePath: executablePath) {
            MCPSetupStepsView(setup: setup, home: home)
                .id(client)
                // Sheets stay centered when their height changes. The same height for most assistants
                // keeps the picker under the pointer while people click through them.
                .frame(minHeight: 234, alignment: .top)
        } else {
            MessageRow(.needsYou, """
            Move OpenASO to your Applications folder first. Your assistant has to find it there each time. \
            Quit OpenASO, drag it to Applications and open it there.
            """)
        }
    }

    private var assistantPicker: some View {
        Picker("Assistant", selection: $client) {
            ForEach(MCPClient.allCases) { client in
                Text(client.name).tag(client)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fillingWidth()
        // Purple is for "Copy".
        .tint(Color(white: 0.45))
    }
}

/// The part between the top and the bottom of the sheet. It scrolls only if the window is too small for all of it.
/// Lines show then that there is more.
private struct ScrollingMiddle<Content: View>: View {
    let width: CGFloat
    @Binding var position: ScrollPosition
    @ViewBuilder var content: Content

    @State private var isCut = false

    var body: some View {
        ScrollingMiddleLayout {
            ScrollView {
                content
                    // A scroll bar that is always visible takes its room from the margin. No line wraps because of it.
                    .frame(width: width)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .scrollPosition($position)
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height > $0.containerSize.height + 1 } action: { isCut = $1 }
        }
        .overlay(alignment: .top) { line }
        .overlay(alignment: .bottom) { line }
    }

    @ViewBuilder
    private var line: some View {
        if isCut {
            Divider()
        }
    }
}

/// As tall as the content, or lower if the window is too small for that, but always tall enough for the steps.
///
/// macOS makes a sheet fit into its window as long as it can get smaller. The Settings window would leave room for
/// one line. With this the sheet hangs over the edge there, the way sheets that can't scroll do.
private struct ScrollingMiddleLayout: Layout {
    /// The steps of every assistant fit in it, and the sheet still fits into the smallest main window.
    private static let smallestHeight: CGFloat = 428

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let whole = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let height = max(proposal.height ?? whole.height, Self.smallestHeight)
        return CGSize(width: whole.width, height: min(whole.height, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The whole line opens and closes it, not only the small arrow.
private struct WholeLineDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                configuration.isExpanded.toggle()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .fontWeight(.semibold)
                        .foregroundStyle(.caption)
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .frame(width: 14, alignment: .leading)
                    configuration.label
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if configuration.isExpanded {
                configuration.content
                    .padding(.leading, 24)
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func fillingWidth() -> some View {
        if #available(macOS 26.0, *) {
            buttonSizing(.flexible)
        } else {
            self
        }
    }
}

#Preview("Connect an AI Assistant") {
    MCPServerSheet(executablePath: "/Applications/OpenASO.app/Contents/MacOS/OpenASO")
        .openASOPreviewEnvironment(OpenASOPreviewContainer<Void> { _ in })
}
