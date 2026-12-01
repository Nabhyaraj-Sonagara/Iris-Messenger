import SwiftUI
import SwiftData

/// The sidebar: Macs nearby as a shelf of avatars, then rooms and chats
/// (newest first, with a preview line), message requests, and "This Mac".
struct SidebarView: View {
    @Binding var selection: UUID?

    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(\.localDeviceID) private var localDeviceID
    @Query(sort: \Conversation.lastActivityAt, order: .reverse) private var conversations: [Conversation]
    @Query(sort: \Contact.createdAt) private var contacts: [Contact]

    @State private var search = ""
    @State private var showingAddSheet = false
    @State private var showingRequests = false
    @State private var renameTarget: Contact?
    @State private var renameText = ""
    @State private var isRenaming = false

    private var contactsByDevice: [String: Contact] {
        Dictionary(contacts.map { ($0.deviceID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Chats with accepted contacts, and groups, filtered by the search.
    private var visibleConversations: [Conversation] {
        let byDevice = contactsByDevice
        let query = search.trimmingCharacters(in: .whitespaces)
        return conversations.filter { conversation in
            if !conversation.isGroup {
                guard let other = conversation.memberIDs.first(where: { $0 != localDeviceID }),
                      let contact = byDevice[other], !contact.isRequest else { return false }
            }
            return query.isEmpty || viewModel.title(of: conversation).localizedCaseInsensitiveContains(query)
        }
    }

    private var visibleRooms: [Room] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return viewModel.rooms.sortedRooms.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
        }
    }

    private var requestCount: Int {
        contacts.filter { contact in
            contact.isRequest && (contact.introducedBy == nil
                || conversations.contains { $0.id == Conversation.directID(localDeviceID, contact.deviceID) })
        }.count
    }

    var body: some View {
        List(selection: $selection) {
            if search.isEmpty {
                NearbyShelf()
            }

            if !visibleRooms.isEmpty {
                Section("Rooms") {
                    ForEach(visibleRooms) { room in
                        RoomRow(room: room).tag(room.id)
                    }
                }
            }

            Section {
                ForEach(visibleConversations) { conversation in
                    conversationRow(conversation).tag(conversation.id)
                }
                if requestCount > 0 && search.isEmpty {
                    Button { showingRequests = true } label: {
                        RequestsRow(count: requestCount)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                if !visibleConversations.isEmpty || requestCount > 0 { Text("Chats") }
            }

            if visibleConversations.isEmpty && visibleRooms.isEmpty && !search.isEmpty {
                Text("No chats match “\(search)”")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 20)
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $search, placement: .sidebar, prompt: "Search")
        .navigationTitle("LanLink")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { viewModel.activeSheet = .groupComposer } label: {
                        Label("New Group…", systemImage: "person.2")
                    }
                    Button { viewModel.activeSheet = .roomComposer(durationSeconds: nil) } label: {
                        Label("New Room…", systemImage: "timer")
                    }
                    Divider()
                    Button { showingAddSheet = true } label: {
                        Label("Connect by IP Address…", systemImage: "network")
                    }
                } label: {
                    Label("New", systemImage: "square.and.pencil")
                }
                .help("New group, room or connection")
            }
        }
        .sheet(isPresented: $showingAddSheet) { AddDeviceView() }
        .sheet(isPresented: $showingRequests) { RequestsView() }
        .alert("Rename", isPresented: $isRenaming) {
            TextField("Name", text: $renameText, prompt: Text("John's MacBook"))
            Button("Save") {
                if let target = renameTarget { viewModel.rename(target, to: renameText) }
                renameTarget = nil
            }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        } message: {
            Text("Choose a name for this Mac. Only you see it.")
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { ThisMacFooter() }
    }

    @ViewBuilder
    private func conversationRow(_ conversation: Conversation) -> some View {
        let other = conversation.isGroup ? nil : conversation.memberIDs.first { $0 != localDeviceID }
        let contact = other.flatMap { contactsByDevice[$0] }
        let typingNames = viewModel.typingNames(in: conversation.id)
        let preview = viewModel.preview(of: conversation.id)
        ConversationRow(title: viewModel.title(of: conversation),
                        avatar: conversation.isGroup ? .group : .person(name: viewModel.title(of: conversation)),
                        avatarKey: other ?? conversation.id.uuidString,
                        isOnline: other.map { viewModel.isOnline(deviceID: $0) },
                        isVerified: contact?.trust == .verified,
                        hasPendingKey: contact?.pendingPublicKey != nil,
                        preview: typingNames.isEmpty ? preview?.text : nil,
                        typing: typingNames.isEmpty ? nil : typingNames.joined(separator: ", "),
                        date: preview?.date,
                        unread: viewModel.unreadCounts[conversation.id] ?? 0)
            .contextMenu {
                if let contact {
                    Button("Rename…") {
                        renameTarget = contact
                        renameText = contact.alias ?? ""
                        isRenaming = true
                    }
                    Button("Verify…") { viewModel.verify(deviceID: contact.deviceID) }
                    Divider()
                }
                Button("Delete", role: .destructive) { viewModel.deleteConversation(conversation) }
            }
    }
}

// MARK: - Rows

private struct ConversationRow: View {
    let title: String
    let avatar: AvatarView.Kind
    let avatarKey: String
    let isOnline: Bool?
    let isVerified: Bool
    let hasPendingKey: Bool
    let preview: String?
    let typing: String?
    let date: Date?
    let unread: Int

    var body: some View {
        HStack(spacing: 10) {
            AvatarView(kind: avatar, key: avatarKey, size: 38, isOnline: isOnline)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.body.weight(unread > 0 ? .semibold : .medium))
                        .lineLimit(1)
                    if isVerified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption2)
                            .foregroundStyle(.tint)
                            .help("Verified")
                    }
                    if hasPendingKey {
                        Image(systemName: "exclamationmark.shield.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .help("This Mac may have a new key. Run /verify to check.")
                    }
                    Spacer(minLength: 4)
                    if let date {
                        Text(DateLabel.short(date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 4) {
                    if let typing {
                        Text("\(typing) typing…")
                            .italic()
                            .foregroundStyle(.tint)
                    } else {
                        Text(preview ?? "No messages yet")
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if unread > 0 {
                        Text("\(unread)")
                            .font(.caption2.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(.tint, in: Capsule())
                            .accessibilityLabel("\(unread) unread")
                    }
                }
                .font(.callout)
                .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct RoomRow: View {
    let room: Room

    var body: some View {
        HStack(spacing: 10) {
            AvatarView(kind: .room, key: room.id.uuidString, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(room.title).font(.body.weight(.medium)).lineLimit(1)
                Group {
                    if let endsAt = room.endsAt {
                        Text("Ends \(endsAt, style: .relative)")
                    } else {
                        Text("\(room.members.count) people · not saved")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct RequestsRow: View {
    let count: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "tray.full.fill")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 38, height: 38)
                .background(.quaternary, in: Circle())
            Text("Message Requests")
            Spacer()
            Text("\(count)")
                .font(.callout)
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

// MARK: - Nearby shelf

/// Every Mac reachable right now, as a row of avatars. Click one to chat;
/// drop files on a contact to send them. An avatar ripples when that Mac
/// sends you something.
private struct NearbyShelf: View {
    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(MessageRouter.self) private var router
    @Environment(\.localDeviceID) private var localDeviceID
    @Query private var contacts: [Contact]

    struct Peer: Identifiable {
        let peerID: String
        let key: String
        let name: String
        let isConnected: Bool
        let contact: Contact?
        var id: String { peerID }
    }

    private var peers: [Peer] {
        let byPeer = Dictionary(contacts.map { ($0.peerID, $0) }, uniquingKeysWith: { first, _ in first })
        let byDevice = Dictionary(contacts.map { ($0.deviceID, $0) }, uniquingKeysWith: { first, _ in first })
        return viewModel.presence.values.map { presence in
            let deviceID = router.session(forPeer: presence.peerID)?.deviceID
            let contact = deviceID.flatMap { byDevice[$0] } ?? byPeer[presence.peerID]
            return Peer(peerID: presence.peerID,
                        key: contact?.deviceID ?? deviceID ?? presence.peerID,
                        name: contact?.displayName ?? presence.name ?? "Unnamed Mac",
                        isConnected: presence.state == .connected,
                        contact: contact)
        }
        .sorted { ($0.isConnected ? 0 : 1, $0.name) < ($1.isConnected ? 0 : 1, $1.name) }
    }

    var body: some View {
        Section("Nearby") {
            let peers = self.peers
            if peers.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .symbolEffect(.variableColor.iterative, options: .repeating)
                    Text("Looking for Macs on this network…")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.vertical, 6)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 4) {
                        ForEach(peers) { peer in
                            NearbyAvatar(peer: peer,
                                         pulse: router.pulses[peer.peerID] ?? 0,
                                         isOpening: viewModel.openingPeerID == peer.peerID) {
                                viewModel.openChat(withPeer: peer.peerID)
                            } onDrop: { urls in
                                guard let contact = peer.contact, !contact.isRequest else { return false }
                                viewModel.sendFiles(urls, whisper: false,
                                                    in: Conversation.directID(localDeviceID, contact.deviceID))
                                return true
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .scrollClipDisabled()
            }
        }
    }
}

private struct NearbyAvatar: View {
    let peer: NearbyShelf.Peer
    let pulse: Int
    let isOpening: Bool
    let onOpen: () -> Void
    let onDrop: ([URL]) -> Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rippleScale: CGFloat = 1
    @State private var rippleOpacity = 0.0
    @State private var isHovering = false
    @State private var isDropTarget = false

    var body: some View {
        Button(action: onOpen) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .stroke(.tint, lineWidth: 2)
                        .frame(width: 52, height: 52)
                        .scaleEffect(rippleScale)
                        .opacity(rippleOpacity)
                    Circle()
                        .stroke(.tint, lineWidth: 2)
                        .frame(width: 58, height: 58)
                        .opacity(isDropTarget ? 1 : 0)
                    AvatarView(kind: .person(name: peer.name), key: peer.key, size: 52,
                               isOnline: peer.isConnected)
                        .opacity(isOpening ? 0.5 : 1)
                        .scaleEffect(isHovering || isDropTarget ? 1.06 : 1)
                    if isOpening { ProgressView().controlSize(.small) }
                }
                .frame(width: 60, height: 60)
                Text(peer.name.split(separator: " ").first.map(String.init) ?? peer.name)
                    .font(.caption)
                    .lineLimit(1)
                    .frame(width: 64)
                    .foregroundStyle(peer.isConnected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.25), value: isHovering)
        .animation(.spring(duration: 0.25), value: isDropTarget)
        .onHover { isHovering = $0 }
        .dropDestination(for: URL.self) { urls, _ in onDrop(urls) } isTargeted: { isDropTarget = $0 }
        .help(peer.contact.map { "\($0.displayName) — click to chat, or drop files to send" }
              ?? "\(peer.name) — click to start a chat")
        .accessibilityLabel("\(peer.name), \(peer.isConnected ? "connected" : "nearby")")
        .onChange(of: pulse) { _, _ in
            guard !reduceMotion else { return }
            rippleScale = 1
            rippleOpacity = 0.9
            withAnimation(.easeOut(duration: 0.9)) {
                rippleScale = 1.4
                rippleOpacity = 0
            }
        }
    }
}

// MARK: - Footer

private struct ThisMacFooter: View {
    @Environment(LanLinkViewModel.self) private var viewModel
    @State private var copied = false

    var body: some View {
        HStack(spacing: 10) {
            AvatarView(kind: .person(name: viewModel.localName), key: viewModel.localDeviceID, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(viewModel.localName).font(.callout.weight(.medium)).lineLimit(1)
                Text(copied ? "Copied" : "ID \(viewModel.yourID)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(viewModel.yourID, forType: .string)
            withAnimation { copied = true }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation { copied = false }
            }
        }
        .help("This Mac. Click to copy your ID.")
    }
}
