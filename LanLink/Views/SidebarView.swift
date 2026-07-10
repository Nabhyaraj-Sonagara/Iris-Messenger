import SwiftUI
import SwiftData

/// Sidebar: saved devices (SwiftData contacts) plus unsaved peers that are
/// currently visible on the network. Each row shows the presence dot and
/// the MAC identity in monospace.
struct SidebarView: View {
    @Binding var selection: String?

    @Environment(LanLinkViewModel.self) private var viewModel
    @Query(sort: \Contact.createdAt) private var contacts: [Contact]

    @State private var showingAddSheet = false
    @State private var renameTarget: Contact?
    @State private var renameText = ""
    @State private var isRenaming = false

    /// Discovered peers that aren't saved contacts yet.
    private var nearbyPeers: [PeerPresence] {
        let saved = Set(contacts.map(\.macAddress))
        return viewModel.presence.values
            .filter { !saved.contains($0.mac) }
            .sorted { $0.mac < $1.mac }
    }

    var body: some View {
        List(selection: $selection) {
            if !contacts.isEmpty {
                Section("Devices") {
                    ForEach(contacts) { contact in
                        DeviceRow(title: contact.displayName,
                                  mac: contact.macAddress,
                                  presence: viewModel.presence[contact.macAddress],
                                  unread: viewModel.unreadCounts[contact.macAddress] ?? 0,
                                  isTyping: viewModel.typingPeers.contains(contact.macAddress))
                            .tag(contact.macAddress)
                            .contextMenu {
                                Button("Rename…") {
                                    renameTarget = contact
                                    renameText = contact.alias ?? ""
                                    isRenaming = true
                                }
                                Button("Delete", role: .destructive) {
                                    viewModel.delete(contact)
                                }
                            }
                    }
                }
            }

            if !nearbyPeers.isEmpty {
                Section("Nearby") {
                    ForEach(nearbyPeers) { peer in
                        DeviceRow(title: peer.name ?? "Device \(peer.mac)",
                                  mac: peer.mac,
                                  presence: peer,
                                  unread: viewModel.unreadCounts[peer.mac] ?? 0,
                                  isTyping: viewModel.typingPeers.contains(peer.mac))
                            .tag(peer.mac)
                    }
                }
            }

            if contacts.isEmpty && nearbyPeers.isEmpty {
                ContentUnavailableView(
                    "Searching…",
                    systemImage: "wifi",
                    description: Text("Looking for LanLink devices on your network.")
                )
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("LanLink")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingAddSheet = true
                } label: {
                    Label("Add Device by MAC", systemImage: "plus")
                }
                .help("Add a device manually when mDNS discovery is blocked")
            }
        }
        .sheet(isPresented: $showingAddSheet) {
            AddDeviceView()
        }
        .alert("Rename Device", isPresented: $isRenaming) {
            TextField("Alias", text: $renameText, prompt: Text("John's MacBook"))
            Button("Save") {
                if let target = renameTarget {
                    viewModel.rename(target, to: renameText)
                }
                renameTarget = nil
            }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        } message: {
            Text("Give this MAC address a friendly name.")
        }
        .safeAreaInset(edge: .bottom) {
            // This device's own identity, always visible.
            VStack(alignment: .leading, spacing: 2) {
                Text("This Mac")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Text(viewModel.localMAC)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.bar)
        }
    }
}

private struct DeviceRow: View {
    @Environment(ThemeManager.self) private var theme

    let title: String
    let mac: String
    let presence: PeerPresence?
    var unread: Int = 0
    var isTyping: Bool = false

    var body: some View {
        HStack(spacing: 10) {
            StatusDot(isOnline: presence?.isOnline == true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(1)
                if isTyping {
                    Text("typing…")
                        .font(.caption2.italic())
                        .foregroundStyle(theme.bubbleTheme.accent)
                } else {
                    Text(mac)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if unread > 0 {
                Text("\(unread)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(theme.bubbleTheme.accent, in: Capsule())
                    .accessibilityLabel("\(unread) unread")
            } else if let latency = presence?.latency {
                Text("\(Int(latency * 1000)) ms")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 2)
    }
}
