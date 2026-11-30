import SwiftUI

/// Connect by IP — for networks where Bonjour is filtered. LanLink dials
/// the host on port 42424, pins the key from that session (a user
/// action), and offers `/verify` straight away.
struct AddDeviceView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(LanLinkViewModel.self) private var viewModel

    @State private var host = ""
    @State private var alias = ""
    @State private var connecting = false

    private var hostIsValid: Bool { !host.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("IP address or host name", text: $host, prompt: Text("192.168.1.42"))
                        .font(.system(.body, design: .monospaced))
                    TextField("Alias (optional)", text: $alias, prompt: Text("John's MacBook"))
                } footer: {
                    Text("LanLink connects on port 42424. After connecting, compare safety codes with /verify to make sure it's the right Mac.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .disabled(connecting)

            Divider()

            HStack {
                if connecting { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Connect") { connect() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!hostIsValid || connecting)
            }
            .padding(12)
        }
        .frame(width: 380, height: 250)
    }

    private func connect() {
        connecting = true
        Task {
            let peerID = await viewModel.connect(toHost: host, alias: alias)
            connecting = false
            if let peerID {
                dismiss()
                viewModel.verifySheetPeerID = peerID
            }
        }
    }
}
