import SwiftUI
import SwiftData

/// The floating glass sidebar: Devices (Macs you message), Groups, Rooms,
/// then Nearby (Macs on the network you haven't messaged), with This Mac
/// at the foot. macOS 26 draws it as a Liquid Glass panel over the chat.
struct SidebarView: View {
    @Binding var selection: UUID?

    @Environment(IrisViewModel.self) private var viewModel
    @Environment(MessageRouter.self) private var router
    @Environment(\.localDeviceID) private var localDeviceID
    @Query(sort: \Conversation.lastActivityAt, order: .reverse) private var conversations: [Conversation]
    @Query(sort: \Contact.createdAt) private var contacts: [Contact]

    @Environment(\.irisStyle) private var style
    @State private var search = ""
    @State private var showingRequests = false

    private var contactsByDevice: [String: Contact] {
        Dictionary(contacts.map { ($0.deviceID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func matches(_ text: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || text.localizedCaseInsensitiveContains(query)
    }

    private struct DeviceItem: Identifiable {
        let conversation: Conversation
        let contact: Contact
        var id: UUID { conversation.id }
    }

    /// One-to-one chats with accepted contacts.
    private var devices: [DeviceItem] {
        let byDevice = contactsByDevice
        return conversations.compactMap { conversation -> DeviceItem? in
            guard !conversation.isGroup,
                  let other = conversation.memberIDs.first(where: { $0 != localDeviceID }),
                  let contact = byDevice[other], !contact.isRequest,
                  matches(contact.displayName) || matches(contact.peerID) else { return nil }
            return DeviceItem(conversation: conversation, contact: contact)
        }
    }

    private var groups: [Conversation] {
        conversations.filter { $0.isGroup && matches(viewModel.title(of: $0)) }
    }

    private var rooms: [Room] {
        viewModel.rooms.sortedRooms.filter { matches($0.title) }
    }

    /// Reachable Macs that aren't accepted contacts yet.
    private var nearby: [NearbyPeer] {
        let byDevice = contactsByDevice
        let byPeer = Dictionary(contacts.map { ($0.peerID, $0) }, uniquingKeysWith: { first, _ in first })
        return viewModel.presence.values.compactMap { presence -> NearbyPeer? in
            let deviceID = router.session(forPeer: presence.peerID)?.deviceID
            let contact = deviceID.flatMap { byDevice[$0] } ?? byPeer[presence.peerID]
            if let contact, !contact.isRequest { return nil }
            let peer = NearbyPeer(peerID: presence.peerID, name: presence.name, latency: presence.latency)
            return matches(peer.name ?? "") || matches(peer.peerID) ? peer : nil
        }
        .sorted { ($0.name ?? "~", $0.peerID) < ($1.name ?? "~", $1.peerID) }
    }

    private var requestCount: Int {
        contacts.filter { contact in
            contact.isRequest && (contact.introducedBy == nil
                || conversations.contains { $0.id == Conversation.directID(localDeviceID, contact.deviceID) })
        }.count
    }

    var body: some View {
        let devices = self.devices
        let groups = self.groups
        let rooms = self.rooms
        let nearby = self.nearby
        let searching = !search.trimmingCharacters(in: .whitespaces).isEmpty

        List(selection: $selection) {
            Section {
                ForEach(devices) { item in
                    deviceRow(item.conversation, item.contact).tag(item.conversation.id)
                }
                if requestCount > 0 && !searching {
                    Button { showingRequests = true } label: { RequestsRow(count: requestCount) }
                        .buttonStyle(.plain)
                }
            } header: {
                if !devices.isEmpty || requestCount > 0 { SectionLabel("Devices") }
            }

            if !groups.isEmpty {
                Section {
                    ForEach(groups) { group in
                        groupRow(group).tag(group.id)
                    }
                } header: { SectionLabel("Groups") }
            }

            if !rooms.isEmpty {
                Section {
                    ForEach(rooms) { room in
                        RoomRow(room: room).tag(room.id)
                    }
                } header: { SectionLabel("Rooms") }
            }

            Section {
                if nearby.isEmpty && !searching {
                    Text("Looking for nearby Macs…")
                        .font(.irisCaption)
                        .foregroundStyle(Palette.inkFaint)
                        .padding(.vertical, Space.s1)
                }
                ForEach(nearby) { peer in
                    Button { viewModel.openChat(withPeer: peer.peerID) } label: {
                        NearbyRow(peer: peer, isOpening: viewModel.openingPeerID == peer.peerID)
                    }
                    .buttonStyle(.plain)
                    .help("Start a chat with \(peer.name ?? "this Mac")")
                }
            } header: { SectionLabel("Nearby") }

            if searching && devices.isEmpty && groups.isEmpty && rooms.isEmpty && nearby.isEmpty {
                Text("Nothing matches “\(search)”")
                    .font(.irisCallout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Space.s5)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(style.tint.opacity(0.07))
        .searchable(text: $search, placement: .sidebar, prompt: "Search")
        .navigationTitle("Iris")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Add Device…") { viewModel.showingAddDevice = true }
                    Button("New Group…") { viewModel.activeSheet = .groupComposer }
                    Button("New Room…") { viewModel.activeSheet = .roomComposer(durationSeconds: nil) }
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .help("Add a device, or start a group or room")
            }
        }
        .sheet(isPresented: $showingRequests) { RequestsView() }
        .safeAreaInset(edge: .bottom, spacing: 0) { ThisMacFooter() }
    }

    private func deviceRow(_ conversation: Conversation, _ contact: Contact) -> some View {
        let presence = viewModel.presence(forDevice: contact.deviceID)
        return DeviceRow(title: contact.alias?.isEmpty == false || contact.deviceName?.isEmpty == false
                            ? contact.displayName : nil,
                         shortID: String(contact.peerID.prefix(8)),
                         online: presence != nil,
                         typing: !viewModel.typingNames(in: conversation.id).isEmpty,
                         unread: viewModel.unreadCounts[conversation.id] ?? 0,
                         latency: presence?.latency,
                         keyChanged: contact.pendingPublicKey != nil)
            .dropDestination(for: URL.self) { urls, _ in
                viewModel.sendFiles(urls, whisper: viewModel.isWhispering(in: conversation.id), in: conversation.id)
                return true
            }
            .contextMenu {
                Button("Rename Device…") { viewModel.renameTarget = contact }
                Button("Encryption Details…") { viewModel.verify(deviceID: contact.deviceID) }
                Divider()
                Button("Delete", role: .destructive) { viewModel.deleteConversation(conversation) }
            }
    }

    private func groupRow(_ group: Conversation) -> some View {
        let typing = viewModel.typingNames(in: group.id)
        return GroupRow(title: viewModel.title(of: group),
                        subtitle: typing.isEmpty ? "\(group.memberIDs.count) members" : nil,
                        typing: !typing.isEmpty,
                        unread: viewModel.unreadCounts[group.id] ?? 0)
            .contextMenu {
                Button("Delete", role: .destructive) { viewModel.deleteConversation(group) }
            }
    }
}

// MARK: - Rows

struct NearbyPeer: Identifiable {
    let peerID: String
    let name: String?
    let latency: TimeInterval?
    var id: String { peerID }
}

/// One Mac: presence, name, its ID, then an unread badge or its latency.
/// With no name the ID is the single line, in mono.
private struct DeviceRow: View {
    let title: String?
    let shortID: String
    let online: Bool
    let typing: Bool
    let unread: Int
    let latency: TimeInterval?
    var keyChanged = false

    var body: some View {
        HStack(spacing: 10) {
            PresenceDot(online: online)
            VStack(alignment: .leading, spacing: Space.hair) {
                HStack(spacing: Space.s1) {
                    if let title {
                        Text(title).font(.irisHeadline)
                    } else {
                        Text(shortID).font(.system(size: 13, weight: .medium, design: .monospaced))
                    }
                    if keyChanged {
                        Image(systemName: "exclamationmark.shield.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.danger)
                            .help("New security key. Verify before sending.")
                            .accessibilityLabel("New security key")
                    }
                }
                .lineLimit(1)
                if typing {
                    Text("typing…")
                        .font(.system(size: 11))
                        .italic()
                        .foregroundStyle(.tint)
                } else if title != nil {
                    Text(shortID)
                        .font(.irisMonoCaption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: Space.s1)
            if unread > 0 {
                UnreadBadge(count: unread)
            } else if online, let latency {
                Text("\(Int((latency * 1000).rounded())) ms")
                    .font(.irisCaption)
                    .monospacedDigit()
                    .foregroundStyle(Palette.inkFaint)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

private struct GroupRow: View {
    let title: String
    let subtitle: String?
    let typing: Bool
    let unread: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "person.2.fill")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .frame(width: 9)
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(title).font(.irisHeadline).lineLimit(1)
                if typing {
                    Text("typing…").font(.system(size: 11)).italic().foregroundStyle(.tint)
                } else if let subtitle {
                    Text(subtitle).font(.irisCaption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: Space.s1)
            UnreadBadge(count: unread)
        }
        .padding(.vertical, 3)
    }
}

private struct RoomRow: View {
    let room: Room

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "timer")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 9)
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(room.title).font(.irisHeadline).lineLimit(1)
                Group {
                    if let endsAt = room.endsAt {
                        Text("Ends \(endsAt, style: .relative)")
                    } else {
                        Text("\(room.members.count) people · not saved")
                    }
                }
                .font(.irisCaption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }
}

private struct NearbyRow: View {
    let peer: NearbyPeer
    let isOpening: Bool

    var body: some View {
        HStack(spacing: 10) {
            PresenceDot(online: true)
            VStack(alignment: .leading, spacing: Space.hair) {
                if let name = peer.name, !name.isEmpty {
                    Text(name).font(.irisHeadline).lineLimit(1)
                    Text(String(peer.peerID.prefix(8))).font(.irisMonoCaption).foregroundStyle(.secondary)
                } else {
                    Text(String(peer.peerID.prefix(8))).font(.system(size: 13, weight: .medium, design: .monospaced))
                }
            }
            Spacer(minLength: Space.s1)
            if isOpening {
                ProgressView().controlSize(.small)
            } else if let latency = peer.latency {
                Text("\(Int((latency * 1000).rounded())) ms")
                    .font(.irisCaption)
                    .monospacedDigit()
                    .foregroundStyle(Palette.inkFaint)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

private struct RequestsRow: View {
    let count: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "tray")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 9)
            Text("Message Requests").font(.irisHeadline)
            Spacer()
            Text("\(count)")
                .font(.irisCaption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

// MARK: - This Mac

/// "This Mac" and its ID. Click to copy the ID.
private struct ThisMacFooter: View {
    @Environment(IrisViewModel.self) private var viewModel
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.hair) {
            Text(copied ? "Copied" : "This Mac · \(viewModel.localName)")
                .font(.irisCaption)
                .foregroundStyle(Palette.inkFaint)
                .lineLimit(1)
                .contentTransition(.opacity)
            Text(viewModel.yourID)
                .font(.irisMonoCaption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.s3)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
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
        .help("Your ID. Click to copy it.")
    }
}
