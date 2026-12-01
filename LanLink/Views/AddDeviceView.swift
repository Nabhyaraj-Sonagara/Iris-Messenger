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
        SheetScaffold(title: "Connect by IP Address",
                      subtitle: "For networks that hide Macs from each other. Then compare safety codes to be sure it's the right Mac.",
                      width: 400) {
            Form {
                TextField("Address", text: $host, prompt: Text("192.168.1.42"))
                    .font(.body.monospaced())
                TextField("Name", text: $alias, prompt: Text("Optional"))
            }
            .formStyle(.grouped)
            .frame(height: 130)
            .disabled(connecting)
        } actions: {
            if connecting { ProgressView().controlSize(.small) }
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Connect") { connect() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!hostIsValid || connecting)
        }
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
