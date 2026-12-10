import SwiftUI
import SwiftData

// Iris v3 (docs/designs/iris-v3.md): the window opens on the place you're
// in. Along the top, everyone here; in the middle, the Room; private
// threads open as panels on the right.

/// The main window's content.
struct PlaceWindow: View {
    @Environment(IrisViewModel.self) private var viewModel
    @Environment(PlaceEngine.self) private var places
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arcs = ArcCenter()

    var body: some View {
        VStack(spacing: 0) {
            PeopleStrip()
            HStack(alignment: .top, spacing: Space.s3) {
                ChatsRail()
                Group {
                    if places.isInside {
                        RoomBoard()
                    } else {
                        RoomLobby()
                    }
                }
                .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)

                if let id = viewModel.selectedConversationID {
                    ThreadPanel(conversationID: id)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding([.horizontal, .bottom], Space.s3)
        }
        .coordinateSpace(.named(ArcSpace.name))
        .overlay { if !reduceMotion { ArcLayer() } }
        .environment(arcs)
        .surfaceBackground()
        .animation(Motion.standard, value: viewModel.selectedConversationID)
        .navigationTitle(places.roster?.name ?? "Iris")
        .navigationSubtitle(places.roster.map { "\($0.members.count) in the Room" } ?? "")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { viewModel.paletteVisible = true } label: {
                    Label("Search", systemImage: "magnifyingglass")
                }
                .help("Search people and commands (⌘K)")
                Menu {
                    Button("Add Device…") { viewModel.showingAddDevice = true }
                    Button("New Group…") { viewModel.activeSheet = .groupComposer }
                    Button("New Private Room…") { viewModel.activeSheet = .roomComposer(durationSeconds: nil) }
                    Divider()
                    Button("Message Requests…") { viewModel.activeSheet = .requests }
                    Button("Past Places…") { viewModel.showingPastPlaces = true }
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .help("Add a device, start a group, or see past places")
            }
        }
    }
}

// MARK: - People strip

/// Everyone on this network running Iris, by full name. Click someone to
/// open a private thread. Chats with people who aren't here are in the
/// Chats column.
struct PeopleStrip: View {
    @Environment(ArcCenter.self) private var arcs: ArcCenter?
    @Environment(IrisViewModel.self) private var viewModel
    @Environment(PlaceEngine.self) private var places
    @Environment(MessageRouter.self) private var router
    @Environment(\.localDeviceID) private var localDeviceID
    @Query(sort: \Contact.createdAt) private var contacts: [Contact]

    struct Person: Identifiable {
        let peerID: String
        let deviceID: String?
        let name: String
        let contact: Contact?
        let inRoom: Bool
        var id: String { peerID }
    }

    private var people: [Person] {
        let byDevice = Dictionary(contacts.map { ($0.deviceID, $0) }, uniquingKeysWith: { first, _ in first })
        return viewModel.presence.values.map { presence in
            let deviceID = router.session(forPeer: presence.peerID)?.deviceID
            let contact = deviceID.flatMap { byDevice[$0] }
            return Person(peerID: presence.peerID, deviceID: deviceID,
                          name: contact?.displayName ?? presence.name ?? String(presence.peerID.prefix(8)),
                          contact: contact,
                          inRoom: deviceID.map { places.roster?.contains($0) == true } ?? false)
        }
        .sorted { ($0.inRoom ? 0 : 1, $0.name) < ($1.inRoom ? 0 : 1, $1.name) }
    }

    var body: some View {
        let people = self.people
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s2) {
                if people.isEmpty {
                    Text("Looking for people nearby…")
                        .font(.irisCaption)
                        .foregroundStyle(Palette.inkFaint)
                        .padding(.horizontal, Space.s2)
                }
                ForEach(people) { person in
                    PersonChip(person: person,
                               unread: unread(for: person),
                               isOpen: isOpen(person),
                               isOpening: viewModel.openingPeerID == person.peerID) {
                        open(person)
                    }
                    .arcAnchor("person:\(person.deviceID ?? person.peerID)", in: arcs)
                }
            }
            .padding(.vertical, Space.s2)
            .padding(.horizontal, Space.s3)
        }
    }

    private func conversationID(for person: Person) -> UUID? {
        guard let contact = person.contact, !contact.isRequest else { return nil }
        return Conversation.directID(localDeviceID, contact.deviceID)
    }

    private func unread(for person: Person) -> Int {
        conversationID(for: person).map { viewModel.unreadCounts[$0] ?? 0 } ?? 0
    }

    private func isOpen(_ person: Person) -> Bool {
        conversationID(for: person) != nil && conversationID(for: person) == viewModel.selectedConversationID
    }

    private func open(_ person: Person) {
        if let id = conversationID(for: person) {
            viewModel.selectedConversationID = viewModel.selectedConversationID == id ? nil : id
        } else {
            viewModel.openChat(withPeer: person.peerID)
        }
    }
}

private struct PersonChip: View {
    let person: PeopleStrip.Person
    let unread: Int
    let isOpen: Bool
    let isOpening: Bool
    let action: () -> Void

    @Environment(\.irisStyle) private var style

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isOpening {
                    ProgressView().controlSize(.mini)
                }
                Text(person.name)
                    .font(.irisLabel)
                    .lineLimit(1)
                    .fixedSize()
                UnreadBadge(count: unread)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background {
                Capsule().fill(isOpen ? AnyShapeStyle(.tint.opacity(0.22))
                               : person.inRoom ? AnyShapeStyle(.tint.opacity(0.10)) : AnyShapeStyle(Palette.hairline))
            }
            .overlay {
                Capsule().stroke(person.inRoom ? AnyShapeStyle(.tint.opacity(0.45)) : AnyShapeStyle(Color.clear), lineWidth: 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(person.inRoom ? "\(person.name) · in the Room" : "\(person.name) · here")
        .accessibilityLabel("\(person.name), \(person.inRoom ? "in the Room" : "here")")
    }
}

/// The home screen's left column: every chat you have, here or not,
/// with message requests on top. Click one to open it beside the Room.
struct ChatsRail: View {
    @Environment(ArcCenter.self) private var arcs: ArcCenter?
    @Environment(IrisViewModel.self) private var viewModel
    @Environment(\.localDeviceID) private var localDeviceID
    @Query(sort: \Conversation.lastActivityAt, order: .reverse) private var conversations: [Conversation]
    @Query(sort: \Contact.createdAt) private var contacts: [Contact]

    private var requestCount: Int { contacts.filter { $0.isRequest && $0.introducedBy == nil }.count }

    private var threads: [Conversation] {
        let accepted = Set(contacts.filter { !$0.isRequest }.map(\.deviceID))
        return conversations.filter { conversation in
            conversation.isGroup || conversation.memberIDs.contains { $0 != localDeviceID && accepted.contains($0) }
        }
    }

    private let shape = RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)

    var body: some View {
        let threads = self.threads
        let rooms = viewModel.rooms.sortedRooms
        VStack(alignment: .leading, spacing: 0) {
            Text("Chats")
                .serif(.titleSerif)
                .padding(.horizontal, Space.s4)
                .padding(.top, Space.s3)
                .padding(.bottom, Space.s2)
            ScrollView {
                LazyVStack(spacing: Space.hair) {
                    if requestCount > 0 {
                        RailButton(isSelected: false, action: { viewModel.activeSheet = .requests }) {
                            HStack(spacing: Space.s2) {
                                Image(systemName: "tray").foregroundStyle(.tint)
                                Text("Message Requests").font(.irisHeadline)
                                Spacer(minLength: 0)
                                UnreadBadge(count: requestCount)
                            }
                        }
                    }
                    ForEach(rooms) { room in
                        RailButton(isSelected: viewModel.selectedConversationID == room.id,
                                   action: { toggle(room.id) }) {
                            VStack(alignment: .leading, spacing: Space.hair) {
                                Text(room.title).font(.irisHeadline).lineLimit(2)
                                Text("Private room · \(room.members.count) people")
                                    .font(.irisCaption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    ForEach(threads) { conversation in
                        RailButton(isSelected: viewModel.selectedConversationID == conversation.id,
                                   action: { toggle(conversation.id) }) {
                            ChatRow(title: viewModel.title(of: conversation),
                                    preview: viewModel.cachedPreview(of: conversation),
                                    isGroup: conversation.isGroup,
                                    unread: viewModel.unreadCounts[conversation.id] ?? 0)
                        }
                        .arcAnchor("row:\(conversation.id)", in: arcs)
                    }
                    if threads.isEmpty && rooms.isEmpty {
                        Text("No chats yet. Click someone above to start one.")
                            .font(.irisCallout)
                            .foregroundStyle(.secondary)
                            .padding(Space.s3)
                    }
                }
                .padding(.horizontal, Space.s2)
                .padding(.bottom, Space.s3)
            }
            .softScrollEdges()
        }
        .frame(width: 250)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Palette.surfaceSunken.opacity(0.6), in: shape)
        .overlay { shape.stroke(Palette.hairline, lineWidth: 1) }
    }

    private func toggle(_ id: UUID) {
        viewModel.selectedConversationID = viewModel.selectedConversationID == id ? nil : id
    }
}

/// One row in the Chats column: a button with a selected wash.
private struct RailButton<Label: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label()
                .padding(.horizontal, Space.s3)
                .padding(.vertical, Space.s2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .fill(isSelected ? AnyShapeStyle(.tint.opacity(0.20))
                              : hovering ? AnyShapeStyle(Palette.hairline) : AnyShapeStyle(Color.clear))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A chat's name, its last message and when, and how many are unread.
/// The preview comes from the view model's cache, not a query per row.
private struct ChatRow: View {
    let title: String
    let preview: (text: String, date: Date)?
    let isGroup: Bool
    let unread: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Space.hair) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                Text(title)
                    .font(.irisHeadline)
                    .fontWeight(unread > 0 ? .semibold : .medium)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if let date = preview?.date {
                    Text(DateLabel.day(date) == "Today" ? DateLabel.time(date) : DateLabel.day(date))
                        .font(.irisCaption)
                        .foregroundStyle(Palette.inkFaint)
                        .fixedSize()
                }
            }
            HStack(spacing: Space.s2) {
                Text(preview?.text ?? (isGroup ? "Group" : "No messages yet"))
                    .font(.irisCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                UnreadBadge(count: unread)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Thread panel

/// A soft shadow around a shape, drawn from the shape alone and cut away
/// inside it, so whatever the panel shows (a blurred desktop under
/// See-through window, say) is untouched. A plain shape's blur is drawn
/// once and reused; nothing in the thread can make it redraw.
private struct OutsideShadow<S: Shape>: View {
    let shape: S

    var body: some View {
        shape.fill(.black.opacity(0.10))
            .offset(y: 6)
            .blur(radius: 16)
            .mask {
                Rectangle().padding(-64)
                    .overlay { shape.blendMode(.destinationOut) }
                    .compositingGroup()
            }
            .allowsHitTesting(false)
    }
}

/// A private thread (or group, or private room) as a glass-edged panel.
struct ThreadPanel: View {
    let conversationID: UUID
    @Environment(IrisViewModel.self) private var viewModel

    private let shape = RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)

    var body: some View {
        Group {
            if viewModel.rooms.rooms[conversationID] != nil {
                RoomChatView(roomID: conversationID, onClose: close)
            } else {
                ChatView(conversationID: conversationID, onClose: close)
            }
        }
        .id(conversationID)
        .frame(minWidth: 320, idealWidth: 400, maxWidth: 460, maxHeight: .infinity)
        .clipShape(shape)
        .overlay { shape.stroke(Palette.hairline, lineWidth: 1) }
        // The shadow comes from a plain shape behind the panel. A shadow on
        // the panel itself is worked out from everything inside it, every
        // message included, whenever anything in it changes, so long
        // threads (and every frame of the Iris animation) got slower and
        // slower.
        .background { OutsideShadow(shape: shape) }
    }

    private func close() { viewModel.selectedConversationID = nil }
}

// MARK: - Lobby

/// No Room yet: the Rooms advertised here, or open one.
struct RoomLobby: View {
    @Environment(IrisViewModel.self) private var viewModel
    @Environment(PlaceEngine.self) private var places
    @State private var newName = ""

    var body: some View {
        ScrollView {
            VStack(spacing: Space.s6) {
                VStack(spacing: Space.s2) {
                    IrisMark(size: 56)
                    Text(places.nearby.isEmpty ? "You're the first one here" : "Rooms here")
                        .serif(.display)
                    Text(places.nearby.isEmpty
                         ? "Open a Room for this place. Everyone nearby running Iris can knock, and you let them in."
                         : "Knock to join. The host lets you in.")
                        .font(.irisCallout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                }
                .padding(.top, Space.s8)

                if !places.nearby.isEmpty {
                    VStack(spacing: Space.s2) {
                        ForEach(places.nearby) { place in
                            NearbyRoomCard(place: place)
                        }
                    }
                    .frame(maxWidth: 420)
                }

                VStack(spacing: Space.s2) {
                    if !places.nearby.isEmpty {
                        SectionLabel("Or open your own")
                    }
                    HStack(spacing: Space.s2) {
                        TextField("Room name", text: $newName, prompt: Text(defaultName))
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(open)
                        Button("Open Room", action: open)
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: 420)
                }

                if !places.mementos.isEmpty {
                    Button("Past Places (\(places.mementos.count))…") { viewModel.showingPastPlaces = true }
                        .plainAccentButtonStyle()
                        .font(.irisLabel)
                }
            }
            .padding(Space.s6)
            .frame(maxWidth: .infinity)
        }
    }

    private var defaultName: String {
        let first = viewModel.localName.split(separator: " ").first.map(String.init) ?? viewModel.localName
        return "\(first)'s Room"
    }

    private func open() {
        let name = newName
        newName = ""
        Task { await places.openRoom(named: name.isEmpty ? defaultName : name) }
    }
}

private struct NearbyRoomCard: View {
    let place: NearbyPlace
    @Environment(PlaceEngine.self) private var places

    private var isKnocking: Bool { places.knocking?.id == place.id }

    var body: some View {
        HStack(spacing: Space.s3) {
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(place.advert.name).font(.irisHeadline)
                Text("Hosted by \(place.hostName) · \(place.advert.count) inside")
                    .font(.irisCaption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isKnocking {
                ProgressView().controlSize(.small)
                Button("Cancel") { places.cancelKnock() }
                    .plainAccentButtonStyle()
            } else {
                Button("Knock") { Task { await places.knock(on: place) } }
                    .glassButtonStyle()
                    .disabled(places.knocking != nil)
            }
        }
        .padding(Space.s3)
        .background(Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Radius.md, style: .continuous).stroke(Palette.hairline, lineWidth: 1) }
    }
}

// MARK: - The Room board

/// The shared board: everyone in the Room, names on runs of messages.
struct RoomBoard: View {
    @Environment(ArcCenter.self) private var arcs: ArcCenter?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(PlaceEngine.self) private var places
    @Environment(\.localDeviceID) private var localDeviceID
    @Environment(\.messageTextScale) private var textScale
    @State private var draft = ""
    @State private var showingPeople = false
    @State private var editingID: UUID?

    private var visiblePosts: [PlacePost] {
        places.posts.filter { !places.isMuted($0.senderID) }
    }

    var body: some View {
        let posts = visiblePosts
        let rows = ChatLayout.rows(posts.map { ChatLayout.Entry(senderID: $0.senderID, timestamp: $0.sentAt) })
        ScrollView {
            LazyVStack(spacing: 0) {
                NoticeCapsule(systemImage: "lock.shield",
                              text: "Everyone in the Room sees these messages. Each one is encrypted to each person.")
                    .padding(.top, Space.s3)
                    .padding(.bottom, Space.s2)
                if posts.isEmpty {
                    VStack(spacing: Space.s2) {
                        Text("The Room is quiet").serif(.titleSerif)
                        Text("Say hello to everyone here.")
                            .font(.irisCallout)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 72)
                }
                ForEach(Array(posts.enumerated()), id: \.element.id) { index, post in
                    if let day = rows[index].dayHeader {
                        DayHeader(date: day)
                    }
                    PostRow(post: post, fromMe: post.senderID == localDeviceID,
                            startsRun: rows[index].startsRun || rows[index].dayHeader != nil,
                            endsRun: rows[index].endsRun,
                            onEdit: post.senderID == localDeviceID ? { beginEditing(post) } : nil,
                            isEditing: editingID == post.id)
                }
            }
            .padding(.horizontal, Space.s4)
            .padding(.bottom, Space.s3)
        }
        .defaultScrollAnchor(.bottom)
        .softScrollEdges()
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: Space.s2) {
                header
                ForEach(places.knocks) { knock in
                    KnockNotice(knock: knock)
                }
            }
            .padding(.vertical, Space.s2)
            .panelHeaderBackground()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ComposerBar(draft: $draft, placeholder: "Say something to the room…", onSend: send, arcKey: "send:room",
                        isEditing: editingID != nil, onCancelEdit: cancelEditing, onEditLast: editLast)
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Radius.xl, style: .continuous).stroke(Palette.hairline, lineWidth: 1) }
    }

    private func beginEditing(_ post: PlacePost) {
        editingID = post.id
        draft = post.text
    }

    private func cancelEditing() {
        editingID = nil
        draft = ""
    }

    private func editLast() {
        guard let last = places.posts.last(where: { $0.senderID == localDeviceID }) else { return }
        beginEditing(last)
    }

    private var header: some View {
        HStack(spacing: Space.s3) {
            if let roster = places.roster {
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(roster.name).serif(.titleSerif).lineLimit(2)
                        .arcAnchor("board", in: arcs)
                    Text(places.isHost ? "You're hosting · \(roster.members.count) inside"
                                       : "Hosted by \(roster.host?.name ?? "someone") · \(roster.members.count) inside")
                        .font(.irisCaption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: Space.s2)
            HStack(spacing: Space.s1) {
                Button { showingPeople = true } label: { Image(systemName: "person.2") }
                    .buttonStyle(IconButtonStyle())
                    .help("People in the Room")
                    .accessibilityLabel("People in the Room")
                    .popover(isPresented: $showingPeople, arrowEdge: .bottom) { RoomPeopleView() }
                Button { Task { await places.leave() } } label: {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                }
                .buttonStyle(IconButtonStyle())
                .help(places.isHost ? "Leave the Room (hosting passes on)" : "Leave the Room")
                .accessibilityLabel("Leave Room")
            }
            .padding(3)
            .glassSurface(in: Capsule(), weight: .strong)
        }
        .padding(.horizontal, Space.s4)
    }

    private func send() {
        let text = draft
        if let editingID {
            cancelEditing()
            Task { await places.edit(editingID, to: text) }
            return
        }
        draft = ""
        guard PlaceRules.validText(text) != nil else { return }
        if !reduceMotion { arcs?.launch(from: "send:room", to: ["board"]) { true } }
        Task { await places.post(text) }
    }
}

/// One post: a bubble, the sender's name on the first of a run.
private struct PostRow: View {
    let post: PlacePost
    let fromMe: Bool
    let startsRun: Bool
    let endsRun: Bool
    var onEdit: (() -> Void)?
    var isEditing = false

    @Environment(\.messageTextScale) private var textScale

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            if fromMe { Spacer(minLength: 0) }
            VStack(alignment: fromMe ? .trailing : .leading, spacing: Space.s1) {
                if !fromMe && startsRun {
                    Text(post.senderName)
                        .font(.irisCaption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Space.s3)
                }
                Text(post.text)
                    .font(.irisBody(scale: textScale))
                    .lineSpacing(3 * textScale)
                    .padding(.horizontal, Space.s3)
                    .padding(.vertical, Space.s2)
                    .bubble(fromMe: fromMe, position: BubblePosition(startsRun: startsRun, endsRun: endsRun))
                    .opacity(isEditing ? 0.55 : 1)
                    .textSelection(.enabled)
                    .contextMenu {
                        if let onEdit { Button("Edit", action: onEdit) }
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(post.text, forType: .string)
                        }
                    }
                if endsRun || post.editedAt != nil {
                    Text(post.editedAt != nil ? "Edited · \(DateLabel.time(post.sentAt))" : DateLabel.time(post.sentAt))
                        .font(.irisCaption)
                        .foregroundStyle(Palette.inkFaint)
                        .padding(.horizontal, Space.s1)
                }
            }
            .containerRelativeFrame(.horizontal, alignment: fromMe ? .trailing : .leading) { width, _ in
                min(width * 0.72, 440)
            }
            if !fromMe { Spacer(minLength: 0) }
        }
        .padding(.top, startsRun ? Space.s4 : Space.hair)
    }
}

/// "Maya wants to join": Let In or Not Now, for the host.
private struct KnockNotice: View {
    let knock: PlaceKnock
    @Environment(PlaceEngine.self) private var places

    var body: some View {
        NoticeCapsule(systemImage: "hand.raised", text: "\(knock.name) wants to join") {
            Button("Not Now") { Task { await places.deny(knock) } }
                .plainAccentButtonStyle()
                .controlSize(.small)
                .font(.irisLabel)
            Button("Let In") { Task { await places.admit(knock) } }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .font(.irisLabel)
        }
        .padding(.horizontal, Space.s4)
    }
}

/// Who's in the Room. The host can let everyone in and remove people;
/// anyone can mute someone on their own Mac.
private struct RoomPeopleView: View {
    @Environment(PlaceEngine.self) private var places
    @Environment(\.localDeviceID) private var localDeviceID
    @State private var confirmingRemoval: PlaceMember?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            if let roster = places.roster {
                SectionLabel("\(roster.members.count) of \(PlaceRoster.maxMembers) inside")
                ForEach(roster.members) { member in
                    HStack(spacing: Space.s2) {
                        PresenceDot(online: places.isReachable(member))
                        Text(member.deviceID == localDeviceID ? "You" : member.name).font(.irisHeadline)
                        if member.deviceID == roster.hostID {
                            Text("Host").font(.irisCaption).foregroundStyle(Palette.inkFaint)
                        }
                        Spacer()
                        if member.deviceID != localDeviceID {
                            Button(places.isMuted(member.deviceID) ? "Unmute" : "Mute") {
                                places.toggleMute(member.deviceID)
                            }
                            .plainAccentButtonStyle()
                            .font(.irisLabel)
                            if places.isHost {
                                Button("Remove") { confirmingRemoval = member }
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(Palette.danger)
                                    .font(.irisLabel)
                            }
                        }
                    }
                }
                Rectangle().fill(Palette.hairline).frame(height: 1)
                if places.isHost {
                    Toggle("Let everyone in", isOn: Binding(get: { roster.letEveryoneIn },
                                                           set: { on in Task { await places.setLetEveryoneIn(on) } }))
                }
                Toggle("Keep a memento after I leave", isOn: Binding(get: { places.keepsMemento },
                                                                    set: { places.setKeepMemento($0) }))
            }
        }
        .font(.irisCallout)
        .padding(Space.s4)
        .frame(width: 300)
        .confirmationDialog("Remove \(confirmingRemoval?.name ?? "")?",
                            isPresented: Binding(get: { confirmingRemoval != nil },
                                                 set: { if !$0 { confirmingRemoval = nil } })) {
            Button("Remove", role: .destructive) {
                if let member = confirmingRemoval { Task { await places.remove(member.deviceID) } }
                confirmingRemoval = nil
            }
        } message: {
            Text("They leave the Room and can't knock again.")
        }
    }
}

// MARK: - Past places

/// Mementos: Rooms you've left, as postcards.
struct PastPlacesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PlaceEngine.self) private var places
    @State private var open: PlaceRecord?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if open != nil {
                    Button { open = nil } label: { Label("Past Places", systemImage: "chevron.left") }
                        .plainAccentButtonStyle()
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(Space.s4)
            if let record = open {
                MementoView(record: record)
            } else {
                grid
            }
        }
        .frame(width: 560, height: 520)
    }

    private var grid: some View {
        ScrollView {
            VStack(spacing: Space.s4) {
                Text("Past Places").serif(.display)
                if places.mementos.isEmpty {
                    Text("When you leave a Room, it's kept here as a memento.")
                        .font(.irisCallout)
                        .foregroundStyle(.secondary)
                        .padding(.top, Space.s6)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: Space.s3)], spacing: Space.s3) {
                    ForEach(places.mementos) { record in
                        Button { open = record } label: { Postcard(record: record) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Delete Memento", role: .destructive) { places.deleteMemento(record.roomID) }
                            }
                    }
                }
            }
            .padding([.horizontal, .bottom], Space.s6)
        }
    }
}

private struct Postcard: View {
    let record: PlaceRecord
    @Environment(\.irisStyle) private var style

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text(record.name).serif(.titleSerif).lineLimit(1)
            Text(record.joinedAt.formatted(date: .long, time: .omitted))
                .font(.irisCaption)
                .foregroundStyle(.secondary)
            Spacer(minLength: Space.s3)
            Text("\(record.people.count) people · \(record.posts.count) messages")
                .font(.irisCaption)
                .foregroundStyle(Palette.inkFaint)
        }
        .padding(Space.s4)
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .fill(LinearGradient(colors: [style.tint.opacity(0.22), style.tint.opacity(0.06)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .overlay { RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).stroke(Palette.hairline, lineWidth: 1) }
        .contentShape(Rectangle())
    }
}

/// A memento, read-only.
private struct MementoView: View {
    let record: PlaceRecord
    @Environment(\.localDeviceID) private var localDeviceID

    var body: some View {
        let rows = ChatLayout.rows(record.posts.map { ChatLayout.Entry(senderID: $0.senderID, timestamp: $0.sentAt) })
        ScrollView {
            LazyVStack(spacing: 0) {
                VStack(spacing: Space.s1) {
                    Text(record.name).serif(.titleSerif)
                    Text("\(record.joinedAt.formatted(date: .long, time: .shortened)) · hosted by \(record.hostName)")
                        .font(.irisCaption)
                        .foregroundStyle(.secondary)
                    Text(record.people.joined(separator: ", "))
                        .font(.irisCaption)
                        .foregroundStyle(Palette.inkFaint)
                        .multilineTextAlignment(.center)
                }
                .padding(.bottom, Space.s3)
                ForEach(Array(record.posts.enumerated()), id: \.element.id) { index, post in
                    if let day = rows[index].dayHeader { DayHeader(date: day) }
                    PostRow(post: post, fromMe: post.senderID == localDeviceID,
                            startsRun: rows[index].startsRun || rows[index].dayHeader != nil,
                            endsRun: rows[index].endsRun)
                }
            }
            .padding(.horizontal, Space.s4)
            .padding(.bottom, Space.s4)
        }
        .surfaceBackground()
    }
}
