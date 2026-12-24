import SwiftUI

/// State, port and URL of the server for assistants that ask for a URL.
struct MCPHTTPServerView: View {
    @Environment(AppServices.self) private var services

    let client: MCPClient

    @State private var portText = ""

    private var state: OpenASOMCPServerController.State { services.mcpServerController.state }
    private var port: Int? { MCPHTTPServer.port(in: portText) }

    var body: some View {
        let url = state.endpointURL?.absoluteString ?? MCPHTTPServer.url(port: services.settingsStore.mcpServerPort)
        let setup = MCPHTTPServer.setup(for: client, url: url)

        VStack(alignment: .leading, spacing: 12) {
            Text("Only needed if your assistant asks for a URL. Start it again after each launch.")
                .fixedSize(horizontal: false, vertical: true)

            if let failure = state.failure {
                MessageRow(error: failure)
            }

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow {
                    label("Server")
                    HStack {
                        status
                        Spacer()
                        startButton
                    }
                }
                if !state.isRunning {
                    GridRow {
                        label("Port")
                        portField
                    }
                }
                GridRow {
                    label("URL")
                    HStack {
                        Text(url)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                        Spacer()
                        CopyButton(name: "Copy URL", text: url)
                    }
                }
            }

            Text(setup.instruction)
                .fixedSize(horizontal: false, vertical: true)
            if let command = setup.command {
                MCPCopyBox(copyName: "Copy Command", text: command)
            }
        }
        .onChange(of: services.settingsStore.mcpServerPort, initial: true) { _, savedPort in
            if port != savedPort { portText = String(savedPort) }
        }
        .onChange(of: port) {
            if let port { services.settingsStore.saveMCPServerPort(port) }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).foregroundStyle(.caption)
    }

    private var status: some View {
        HStack(spacing: 6) {
            if state.isBusy {
                ProgressView().controlSize(.small)
            } else if state.isRunning {
                Image(systemName: "circle.fill").imageScale(.small).foregroundStyle(.positive)
            }
            // The message above says that it failed.
            Text(state.failure == nil ? state.title : "Off")
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var startButton: some View {
        switch state {
        case .running, .stopping:
            Button("Stop Server") { services.mcpServerController.stop() }
                .disabled(state.isBusy)
        case .stopped, .starting, .failed:
            Button("Start Server", action: startServer)
                .disabled(state.isBusy || port == nil)
        }
    }

    private func startServer() {
        guard port != nil else { return }
        services.mcpServerController.start()
    }

    private var portField: some View {
        HStack(spacing: 8) {
            TextField("Port", text: $portText)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .frame(width: 70)
                .disabled(state.isBusy)
                // Without this, Return would press "Copy", the main button of the sheet.
                .onSubmit(startServer)
            if port == nil {
                Text("Enter a number from \(String(MCPServerPort.minimum)) to \(String(MCPServerPort.maximum)).")
                    .font(.subheadline)
                    .foregroundStyle(.negative)
            } else if state.failure != nil {
                Text("Enter another number and start the server again.").captionText()
            }
        }
    }
}
