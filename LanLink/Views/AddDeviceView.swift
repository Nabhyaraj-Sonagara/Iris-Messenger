import SwiftUI

/// "Add Device by MAC" — the escape hatch for networks where mDNS/Bonjour
/// is filtered. The user supplies the peer's MAC (identity) and current IP
/// (transport); LanLink dials the IP directly on its fixed port and the
/// E2EE handshake proceeds exactly as it would after discovery.
struct AddDeviceView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(LanLinkViewModel.self) private var viewModel

    @State private var mac = ""
    @State private var host = ""
    @State private var alias = ""

    private var macIsValid: Bool { MACAddress.isValid(mac) }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("MAC Address", text: $mac,
                              prompt: Text("A4:83:E7:2B:19:F0"))
                        .font(.system(.body, design: .monospaced))
                    TextField("IP Address", text: $host,
                              prompt: Text("192.168.1.42"))
                        .font(.system(.body, design: .monospaced))
                    TextField("Alias (optional)", text: $alias,
                              prompt: Text("John's MacBook"))
                } footer: {
                    Text("Find both on the other Mac in System Settings → Network, or in LanLink's own sidebar footer. The device is saved to your sidebar and dialed directly on port 42424.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Add Device") {
                    viewModel.addManualDevice(mac: mac, host: host, alias: alias)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!macIsValid)
            }
            .padding(12)
        }
        .frame(width: 380, height: 300)
    }
}
