import SwiftUI

/// The way to connect AI assistants. Below it, for the few who need it, the HTTP server.
struct MCPServerSettingsTab: View {
    @Environment(AppServices.self) private var services

    @State private var showsConnectSheet = false
    @State private var showsServer = false

    var body: some View {
        SettingsPage {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text("With OpenASO's MCP server, AI assistants such as Codex and Claude can answer questions "
                        + "about your apps, keywords, ranks and reviews.")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("Connect an AI Assistant…") { showsConnectSheet = true }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }
            Section {
                DisclosureGroup("Advanced: HTTP server", isExpanded: $showsServer) {
                    HTTPServerRows()
                }
            }
        }
        .sheet(isPresented: $showsConnectSheet) {
            MCPServerSheet()
        }
        .onAppear {
            // A running server can only be stopped there, and a failed one explains itself there.
            if services.mcpServerController.state != .stopped { showsServer = true }
        }
    }
}

private struct HTTPServerRows: View {
    @Environment(AppServices.self) private var services

    @State private var portText = ""

    private var controller: OpenASOMCPServerController { services.mcpServerController }
    private var isPortInUse: Bool { controller.state.isRunning || controller.state.isBusy }
    private var port: Int? { MCPHTTPServer.port(in: portText) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Only needed if your assistant asks for a URL. Start it again after each launch.")
                .fixedSize(horizontal: false, vertical: true)

            SettingsStatusRow(HTTPServerStatus.status(for: controller.state)) {
                if let url = controller.state.endpointURL {
                    CopyTextButton("Copy URL", text: url.absoluteString)
                }
                if isPortInUse {
                    Button("Stop Server", action: controller.stop)
                        .disabled(controller.state.isBusy)
                } else {
                    Button("Start Server", action: startServer)
                        .disabled(port == nil)
                }
            }

            LabeledContent {
                TextField("Port", text: $portText, prompt: Text(verbatim: "\(MCPServerPort.defaultValue)"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .monospacedDigit()
                    .frame(width: 80)
                    .disabled(isPortInUse)
                    // Without this, Return would press the main button of the tab.
                    .onSubmit(startServer)
            } label: {
                Text("Port")
                Text(portHint).captionText()
            }
        }
        .padding(.leading, SettingsDisclosureStyle.indent)
        .onChange(of: services.settingsStore.mcpServerPort, initial: true) { _, savedPort in
            if port != savedPort { portText = String(savedPort) }
        }
        .onChange(of: port) { _, port in
            if let port { services.settingsStore.saveMCPServerPort(port) }
        }
    }

    private func startServer() {
        guard port != nil, !isPortInUse else { return }
        controller.start()
    }

    private var portHint: String {
        isPortInUse
            ? "Stop the server to change the port."
            : "A number from \(MCPServerPort.minimum) to \(MCPServerPort.maximum)."
    }
}

/// What Settings says about the HTTP server.
enum HTTPServerStatus {
    static func status(for state: OpenASOMCPServerController.State) -> SettingsStatus {
        switch state {
        case .stopped:
            SettingsStatus(.off, "The server is off")
        case .starting:
            SettingsStatus(.busy, "Starting the server")
        case .running(let url):
            SettingsStatus(.ready, "The server is running", detail: url.absoluteString)
        case .stopping:
            SettingsStatus(.busy, "Stopping the server")
        case .failed(let message):
            SettingsStatus(
                .failed, "The server couldn't start",
                detail: "Another app may be using its port. Choose another port and try again.",
                technicalDetails: message
            )
        }
    }
}
