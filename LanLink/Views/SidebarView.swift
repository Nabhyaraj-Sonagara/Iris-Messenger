import SwiftUI
import SwiftData

/// Sidebar: conversations (direct and group, most recent first), Macs
/// nearby that aren't contacts yet, the Requests row, and "your ID".
struct SidebarView: View {
    @Binding var selection: UUID?

    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(MessageRouter.self) private var router
    @Environment(\.localDeviceID) private var localDeviceID
    @Query(sort: \Conversation.lastActivityAt, order: .reverse) private var conversations: [Conversation]
    @Query(sort: \Contact.createdAt) private var contacts: [Contact]

    @State private var showingAddSheet = false
    @State private var showingComposer = false
    @State private var showingRequests = false
    @State private var renameTarget: Contact?
    @State private var renameText = ""
    @State private var isRenaming = false

    private var contactsByDevice: [String: Contact] {
        Dictionary(contacts.map { ($0.deviceID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Chats with accepted contacts, and groups.
    private var visibleConversations: [Conversation] {
        let byDevice = contactsByDevice
        return conversations.filter { conversation in
            if conversation.isGroup { return true }
            guard let other = conversation.memberIDs.first(where: { $0 != localDeviceID }),
                  let contact = byDevice[other] else { return false }
            return !contact.isRequest
        }
    }

    private var requestCount: Int {
        contacts.filter { contact in
            contact.isRequest && (contact.introducedBy == nil
                || conversations.contains { $0.id == Conversation.directID(localDeviceID, contact.deviceID) })
        }.count
    }

    /// Presence minus peers whose device already has a contact.
    private var nearbyPeers: [PeerPresence] {
        let byDevice = contactsByDevice
        return viewModel.presence.values
            .filter { peer in
                guard let deviceID = router.session(forPeer: peer.peerID)?.deviceID else { return true }
                return byDevice[deviceID] == nil
            }
            .sorted { ($0.name ?? $0.peerID) < ($1.name ?? $1.peerID) }
    }

    var body: some View {
        @Bindable var viewModel = viewModel
        VStack(spacing: 0) {
            Picker("View", selection: $viewModel.sidebarMode) {
                Text("List").tag(SidebarMode.list)
                Text("Radar").tag(SidebarMode.radar)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            if viewModel.sidebarMode == .radar {
                RadarView()
            } else {
                list
            }
        }
        .navigationTitle("LanLink")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showingComposer = true
                } label: {
                    Label("New Group", systemImage: "person.3")
                }
                .help("Start a group chat with your contacts")
                Button {
                    showingAddSheet = true
                } label: {
                    Label("Connect by IP", systemImage: "plus")
                }
                .help("Connect to a Mac by IP address when discovery is blocked")
            }
        }
        .sheet(isPresented: $showingAddSheet) { AddDeviceView() }
        .sheet(isPresented: $showingComposer) { ConversationComposerView() }
        .sheet(isPresented: $showingRequests) { RequestsView() }
        .alert("Rename", isPresented: $isRenaming) {
            TextField("Alias", text: $renameText, prompt: Text("John's MacBook"))
            Button("Save") {
                if let target = renameTarget { viewModel.rename(target, to: renameText) }
                renameTarget = nil
            }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        } message: {
            Text("Give this Mac a friendly name.")
        }
        .safeAreaInset(edge: .bottom) { footer }
    }

    private var list: some View {
        List(selection: $selection) {
            if !viewModel.rooms.rooms.isEmpty {
                Section("Rooms") {
                    ForEach(viewModel.rooms.sortedRooms) { room in
                        Label(room.title, systemImage: "timer")
                            .tag(room.id)
                    }
                }
            }
            if !visibleConversations.isEmpty {
                Section("Chats") {
                    ForEach(visibleConversations) { conversation in
                        conversationRow(conversation)
                            .tag(conversation.id)
                    }
                }
            }

            if !nearbyPeers.isEmpty {
                Section("Nearby") {
                    ForEach(nearbyPeers) { peer in
                        Button {
                            viewModel.openChat(withPeer: peer.peerID)
                        } label: {
                            NearbyRow(peer: peer, isOpening: viewModel.openingPeerID == peer.peerID)
                        }
                        .buttonStyle(.plain)
                        .help("Start a chat with \(peer.name ?? "this Mac")")
                    }
                }
            }

            if visibleConversations.isEmpty && nearbyPeers.isEmpty {
                ContentUnavailableView(
                    "Searching…",
                    systemImage: "wifi",
                    description: Text("Looking for LanLink devices on your network.")
                )
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private func conversationRow(_ conversation: Conversation) -> some View {
        let other = conversation.isGroup ? nil : conversation.memberIDs.first { $0 != localDeviceID }
        let contact = other.flatMap { contactsByDevice[$0] }
        let typingNames = viewModel.typingNames(in: conversation.id)
        ConversationRow(title: viewModel.title(of: conversation),
                        isGroup: conversation.isGroup,
                        subtitle: conversation.isGroup
                            ? "\(conversation.memberIDs.count) members"
                            : (contact?.trust == .verified ? "Verified" : nil),
                        presence: other.flatMap { viewModel.presence(forDevice: $0) },
                        isOnline: other.map { viewModel.isOnline(deviceID: $0) } ?? false,
                        hasPendingKey: contact?.pendingPublicKey != nil,
                        unread: viewModel.unreadCounts[conversation.id] ?? 0,
                        typing: typingNames.isEmpty ? nil : typingNames.joined(separator: ", "))
            .contextMenu {
                if let contact {
                    Button("Rename…") {
                        renameTarget = contact
                        renameText = contact.alias ?? ""
                        isRenaming = true
                    }
                    Button("Verify…") { viewModel.verify(deviceID: contact.deviceID) }
                }
                Button("Delete", role: .destructive) { viewModel.deleteConversation(conversation) }
            }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if requestCount > 0 {
                Button {
                    showingRequests = true
                } label: {
                    HStack {
                        Image(systemName: "tray")
                        Text("Requests (\(requestCount))")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.caption)
                Divider()
            }
            Text("This Mac")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text("Your ID: \(viewModel.yourID)")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.bar)
    }
}

private struct ConversationRow: View {
    @Environment(ThemeManager.self) private var theme

    let title: String
    let isGroup: Bool
    let subtitle: String?
    let presence: PeerPresence?
    let isOnline: Bool
    let hasPendingKey: Bool
    let unread: Int
    let typing: String?

    var body: some View {
        HStack(spacing: 10) {
            if isGroup {
                Image(systemName: "person.3.fill")
                    .font(.caption)
                    .foregroundStyle(theme.bubbleTheme.accent)
                    .frame(width: 14)
            } else {
                StatusDot(isOnline: isOnline)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(title).lineLimit(1)
                    if hasPendingKey {
                        Image(systemName: "exclamationmark.shield.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .help("This Mac may have a new key. Run /verify to check.")
                    }
                }
                if let typing {
                    Text("\(typing) typing…")
                        .font(.caption2.italic())
                        .foregroundStyle(theme.bubbleTheme.accent)
                } else if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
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

private struct NearbyRow: View {
    let peer: PeerPresence
    let isOpening: Bool

    var body: some View {
        HStack(spacing: 10) {
            StatusDot(isOnline: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(peer.name ?? "Unnamed Mac").lineLimit(1)
                Text(peer.state == .connected ? "Connected · tap to chat" : "Visible · tap to chat")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isOpening { ProgressView().controlSize(.small) }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}
