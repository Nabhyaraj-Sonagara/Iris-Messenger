import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// A conversation: the thread on `surface`, filling the window, with the
/// toolbar group and the composer floating over it on glass. Drop files
/// anywhere to send them.
struct ChatView: View {
    let conversationID: UUID
    /// Closes the thread panel.
    var onClose: (() -> Void)?

    @Environment(IrisViewModel.self) private var viewModel
    @Environment(ArcCenter.self) private var arcs: ArcCenter?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.localDeviceID) private var localDeviceID
    @Query private var conversationMatches: [Conversation]
    @Query private var contacts: [Contact]

    @State private var draft = ""
    /// Which message is being edited, and how much history is loaded.
    @State private var editor = ThreadEditor()
    @State private var showingFileImporter = false
    @State private var showingGroupInfo = false
    @State private var showingDeviceInfo = false
    @State private var isDropTargeted = false
    /// Messages from others newer than this animate in.
    @State private var openedAt = Date()

    init(conversationID: UUID, onClose: (() -> Void)? = nil) {
        self.conversationID = conversationID
        self.onClose = onClose
        _conversationMatches = Query(filter: Queries.conversationPredicate(conversationID))
    }

    private var editingID: UUID? { editor.editingID }
    private var conversation: Conversation? { conversationMatches.first }
    private var isGroup: Bool { conversation?.isGroup == true }
    private var isReadOnly: Bool { conversation?.removedSelf == true }
    private var whisperMode: Bool { viewModel.isWhispering(in: conversationID) }

    private var peerDeviceID: String? {
        guard let conversation, !conversation.isGroup else { return nil }
        return conversation.memberIDs.first { $0 != localDeviceID }
    }

    private var peerContact: Contact? {
        guard let peerDeviceID else { return nil }
        return contacts.first { $0.deviceID == peerDeviceID }
    }

    /// Group members (or the direct peer) with a pending key.
    private var pendingKeyContacts: [Contact] {
        let members = Set(conversation?.memberIDs ?? [])
        return contacts.filter { members.contains($0.deviceID) && $0.pendingPublicKey != nil }
    }

    private var presence: PeerPresence? { peerDeviceID.flatMap { viewModel.presence(forDevice: $0) } }
    private var isOnline: Bool {
        guard let conversation else { return false }
        if conversation.isGroup {
            return conversation.memberIDs.contains { $0 != localDeviceID && viewModel.isOnline(deviceID: $0) }
        }
        return peerDeviceID.map { viewModel.isOnline(deviceID: $0) } ?? false
    }
    private var typingNames: [String] { viewModel.typingNames(in: conversationID) }

    private var title: String { conversation.map { viewModel.title(of: $0) } ?? "Chat" }

    private var subtitle: String {
        if !typingNames.isEmpty {
            return isGroup ? "\(typingNames.joined(separator: ", ")) typing…" : "typing…"
        }
        if isReadOnly { return "You're no longer in this group" }
        if let conversation, conversation.isGroup {
            let online = conversation.memberIDs.filter { $0 != localDeviceID && viewModel.isOnline(deviceID: $0) }.count
            return "\(conversation.memberIDs.count) members · \(online) online"
        }
        return peerDeviceID.map { viewModel.shortID(forDevice: $0) } ?? ""
    }

    var body: some View {
        ThreadList(conversationID: conversationID, isGroup: isGroup, isReadOnly: isReadOnly,
                   encryptionNote: encryptionNote, openedAt: openedAt, limit: editor.limit, editor: editor)
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    header
                    keyWarning
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isReadOnly { readOnlyBar } else { composer }
            }
            .surfaceBackground()
            .sheet(isPresented: $showingGroupInfo) {
                if let conversation { GroupInfoView(group: conversation) }
            }
            .onChange(of: viewModel.filePickerRequest) { _, _ in showingFileImporter = true }
            .onChange(of: viewModel.deviceInfoRequest) { _, _ in
                if isGroup { showingGroupInfo = true } else { showingDeviceInfo = true }
            }
            .onChange(of: draft) { _, newValue in viewModel.draftChanged(newValue, in: conversationID) }
            .onChange(of: editor.editingID) { _, id in draft = id == nil ? "" : editor.text }
            .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.item],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    viewModel.sendFiles(urls, whisper: whisperMode, in: conversationID)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard !isReadOnly else { return false }
                viewModel.sendFiles(urls, whisper: whisperMode, in: conversationID)
                return true
            } isTargeted: { isDropTargeted = $0 }
            .overlay { dropOverlay }
    }

    // MARK: - Header

    /// The thread's title bar inside its panel: who, how they're
    /// connected, and one glass group of actions. Every action is also in
    /// the Conversation menu.
    private var header: some View {
        HStack(spacing: Space.s3) {
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(title).font(.irisTitle)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .arcAnchor("thread:\(conversationID)", in: arcs)
                Text(subtitle)
                    .font(typingNames.isEmpty && !isGroup ? .irisMonoCaption : .irisCaption)
                    .italic(!typingNames.isEmpty)
                    .foregroundStyle(typingNames.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                    .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: Space.s2)
            HStack(spacing: Space.s1) {
                if !isGroup, viewModel.canGoLive(conversationID) || viewModel.liveMine.contains(conversationID) {
                    Button { viewModel.toggleLive(in: conversationID) } label: {
                        Image(systemName: "dot.radiowaves.left.and.right")
                    }
                    .buttonStyle(IconButtonStyle(isOn: viewModel.liveMine.contains(conversationID)))
                    .help(liveHelp)
                    .accessibilityLabel("Live")
                    .accessibilityValue(viewModel.isLive(conversationID) ? "On" : "Off")
                }
                if let peerDeviceID {
                    SignalBars(latency: presence?.latency, online: presence != nil)
                        .padding(.horizontal, 6)
                    Button {
                        viewModel.verify(deviceID: peerDeviceID)
                    } label: {
                        Image(systemName: pendingKeyContacts.isEmpty ? "lock.shield" : "exclamationmark.shield.fill")
                    }
                    .buttonStyle(IconButtonStyle())
                    .help(peerContact?.trust == .verified ? "Encryption details · Verified"
                                                          : "Encryption details · Compare safety codes")
                    .accessibilityLabel("Encryption Details")
                    Button { showingDeviceInfo = true } label: { Image(systemName: "info.circle") }
                        .buttonStyle(IconButtonStyle())
                        .help("Device info")
                        .accessibilityLabel("Device Info")
                        .popover(isPresented: $showingDeviceInfo, arrowEdge: .bottom) {
                            if let contact = peerContact {
                                DeviceInfoView(contact: contact, presence: presence)
                            }
                        }
                }
                if isGroup {
                    Button { showingGroupInfo = true } label: { Image(systemName: "info.circle") }
                        .buttonStyle(IconButtonStyle())
                        .help("Members")
                        .accessibilityLabel("Group Info")
                }
                if let onClose {
                    Button(action: onClose) { Image(systemName: "xmark") }
                        .buttonStyle(IconButtonStyle())
                        .keyboardShortcut(.cancelAction)
                        .help("Close (Esc)")
                        .accessibilityLabel("Close")
                }
            }
            .padding(3)
            .glassSurface(in: Capsule(), weight: .strong)
            .fixedSize()
        }
        .padding(.leading, Space.s4)
        .padding(.trailing, Space.s3)
        .padding(.vertical, Space.s2)
        .panelHeaderBackground()
    }

    private var liveHelp: String {
        if viewModel.isLive(conversationID) { return "Live: you both see each other type (⌃⌘L)" }
        if viewModel.liveMine.contains(conversationID) { return "Waiting for \(title) to go Live (⌃⌘L)" }
        if viewModel.livePeer.contains(conversationID) { return "\(title) wants to go Live (⌃⌘L)" }
        return "Go Live: see each other's words as they're typed (⌃⌘L)"
    }

    /// The changed-key warning. One notice at a time, pinned under the toolbar.
    @ViewBuilder
    private var keyWarning: some View {
        if let contact = pendingKeyContacts.first {
            NoticeCapsule(tone: .warning, systemImage: "exclamationmark.shield.fill",
                          text: "\(contact.displayName) has a new security key. Verify before sending.") {
                Button("Verify…") { viewModel.verify(deviceID: contact.deviceID) }
                    .glassButtonStyle()
                    .controlSize(.small)
                    .font(.irisLabel)
            }
            .padding(.horizontal, Space.s4)
            .padding(.top, Space.s2)
        }
    }

    private var readOnlyBar: some View {
        NoticeCapsule(systemImage: "lock", text: "You left this group. You keep what you already received.")
            .padding(.bottom, Space.s4)
    }

    private var encryptionNote: String {
        isGroup ? "Messages in \(title) are end-to-end encrypted to each member."
                : "Messages with \(title) are end-to-end encrypted."
    }

    // MARK: - Composer

    private var composer: some View {
        ComposerBar(draft: $draft,
                    placeholder: "Message \(title)",
                    isWhisper: whisperMode,
                    suggestions: draft.hasPrefix("/") && editingID == nil ? viewModel.commandContext() : nil,
                    onSend: send,
                    onNudge: isOnline ? { viewModel.sendNudge(in: conversationID) } : nil,
                    onAttach: { showingFileImporter = true },
                    onToggleWhisper: { viewModel.toggleWhisper(in: conversationID) },
                    arcKey: "send:\(conversationID)",
                    isEditing: editingID != nil,
                    onCancelEdit: cancelEditing,
                    onEditLast: editLast)
    }

    // MARK: - Editing

    private func cancelEditing() {
        editor.cancel()
        draft = ""
    }

    /// ↑ in an empty composer edits your last message. One fetch, only
    /// when asked.
    private func editLast() {
        guard !isReadOnly else { return }
        let mine = Ordering.sorted(viewModel.conversations.messages(in: conversationID))
            .last { ThreadList.isEditable($0, me: localDeviceID) }
        if let mine { editor.begin(mine) }
    }

    @ViewBuilder
    private var dropOverlay: some View {
        if isDropTargeted {
            ZStack {
                Rectangle().fill(.tint.opacity(0.06))
                NoticeCapsule(systemImage: "arrow.down.doc", text: "Drop to send to \(title)")
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    private func send() {
        let line = draft
        guard !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let editingID {
            viewModel.edit(editingID, to: line)
            cancelEditing()
            return
        }
        draft = ""
        if line.hasPrefix("/"), viewModel.runSlashLine(line) { return }
        guard let message = viewModel.sendMessage(line, whisper: whisperMode, in: conversationID),
              !reduceMotion else { return }
        let targets = (peerDeviceID.map { ["person:\($0)"] } ?? []) + ["row:\(conversationID)", "thread:\(conversationID)"]
        // Reads the message's status directly: no store fetch per check.
        arcs?.launch(from: "send:\(conversationID)", to: targets) {
            message.modelContext != nil && message.status == .delivered
        }
    }
}

// MARK: - The thread

/// What the thread and the composer share: which message is being edited
/// and how much history is loaded. A reference, so handing it to
/// `ThreadList` never makes SwiftUI think the list's inputs changed.
@MainActor
@Observable
final class ThreadEditor {
    static let page = 200

    private(set) var editingID: UUID?
    @ObservationIgnored private(set) var text = ""
    /// How many of the newest messages the thread shows.
    var limit = ThreadEditor.page

    func begin(_ message: Message) {
        text = message.text
        editingID = message.id
    }

    func cancel() { editingID = nil }
}

/// The messages of one conversation. Kept apart from `ChatView` so that
/// typing, presence updates and the header never re-run it: it only
/// redraws when its messages change. Shows the newest `limit` messages,
/// with Show Earlier above them.
private struct ThreadList: View {
    let conversationID: UUID
    let isGroup: Bool
    let isReadOnly: Bool
    let encryptionNote: String
    let openedAt: Date
    let limit: Int
    let editor: ThreadEditor

    @Environment(\.localDeviceID) private var localDeviceID
    @Query private var newest: [Message]

    init(conversationID: UUID, isGroup: Bool, isReadOnly: Bool, encryptionNote: String,
         openedAt: Date, limit: Int, editor: ThreadEditor) {
        self.conversationID = conversationID
        self.isGroup = isGroup
        self.isReadOnly = isReadOnly
        self.encryptionNote = encryptionNote
        self.openedAt = openedAt
        self.limit = limit
        self.editor = editor
        var descriptor = FetchDescriptor<Message>(predicate: Queries.messagePredicate(conversationID),
                                                  sortBy: [SortDescriptor(\.lamport, order: .reverse)])
        descriptor.fetchLimit = limit
        _newest = Query(descriptor)
    }

    /// Your own text, not a file or an event.
    static func isEditable(_ message: Message, me: String) -> Bool {
        message.senderID == me && !message.isSystem && !message.isAttachment
    }

    var body: some View {
        // Every conversation is ordered by (lamport, senderID, id).
        let messages = Ordering.sorted(newest)
        let rows = ChatLayout.rows(messages.map {
            ChatLayout.Entry(senderID: $0.senderID, timestamp: $0.timestamp, isSystem: $0.isSystem)
        })
        let editingID = editor.editingID
        ScrollView {
            LazyVStack(spacing: 0) {
                if newest.count >= limit {
                    Button("Show Earlier Messages") { editor.limit += ThreadEditor.page }
                        .plainAccentButtonStyle()
                        .font(.irisLabel)
                        .padding(.top, Space.s3)
                }
                NoticeCapsule(systemImage: "lock.shield", text: encryptionNote)
                    .padding(.top, Space.s3)
                    .padding(.bottom, Space.s2)
                if messages.isEmpty {
                    VStack(spacing: Space.s2) {
                        Text("No messages yet").serif(.titleSerif)
                        Text("Say hello, or drop a file here to send it.")
                            .font(.irisCallout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 72)
                }
                ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                    if let day = rows[index].dayHeader {
                        DayHeader(date: day)
                    }
                    MessageBubbleView(message: message, isGroup: isGroup,
                                      startsRun: rows[index].startsRun || rows[index].dayHeader != nil,
                                      endsRun: rows[index].endsRun,
                                      arriving: message.senderID != localDeviceID && message.timestamp > openedAt,
                                      onEdit: !isReadOnly && Self.isEditable(message, me: localDeviceID)
                                          ? { editor.begin(message) } : nil,
                                      isEditing: editingID == message.id)
                }
                TypingTail(conversationID: conversationID)
            }
            .padding(.horizontal, Space.s4)
            .padding(.bottom, Space.s3)
        }
        .defaultScrollAnchor(.bottom)
        .softScrollEdges()
    }
}

/// The other person typing, or their Live draft. Its own view, so typing
/// never redraws the thread above it.
private struct TypingTail: View {
    let conversationID: UUID
    @Environment(IrisViewModel.self) private var viewModel

    var body: some View {
        let typingNames = viewModel.typingNames(in: conversationID)
        Group {
            if let draft = viewModel.liveDrafts[conversationID] {
                LiveDraftBubble(text: draft)
            } else if !typingNames.isEmpty {
                TypingIndicatorBubble(name: typingNames.first)
                    .transition(.opacity)
            }
        }
        .animation(Motion.standard, value: typingNames)
    }
}

// MARK: - Composer

/// The message input: one strong-glass capsule with Nudge, Attach, the
/// field, the Whisper toggle and Send. Return sends. In Whisper Mode the
/// moon fills, the text turns italic and the capsule takes the prism rim.
struct ComposerBar: View {
    @Binding var draft: String
    let placeholder: String
    var isWhisper = false
    /// When set, slash-command suggestions show above the field.
    var suggestions: CommandContext?
    let onSend: () -> Void
    /// Nil hides the button (rooms) or, for nudge, disables it while offline.
    var onNudge: (() -> Void)?
    var onAttach: (() -> Void)?
    var onToggleWhisper: (() -> Void)?
    /// Where rainbow arcs start from.
    var arcKey: String?
    /// Editing a message you sent: Send saves, Esc cancels.
    var isEditing = false
    var onCancelEdit: (() -> Void)?
    /// ↑ in an empty field: edit your last message.
    var onEditLast: (() -> Void)?

    @Environment(\.messageTextScale) private var textScale
    @Environment(ArcCenter.self) private var arcs: ArcCenter?
    @FocusState private var focused: Bool

    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: Space.s2) {
            if isEditing {
                HStack(spacing: Space.s2) {
                    Image(systemName: "pencil")
                    Text("Editing message").font(.irisLabel)
                    Spacer()
                    Button("Cancel") { onCancelEdit?() }
                        .plainAccentButtonStyle()
                        .font(.irisLabel)
                        .help("Cancel editing (Esc)")
                }
                .font(.irisCaption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, Space.s3)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if draft.hasPrefix("/") {
                SlashSuggestionsView(draft: draft, context: suggestions)
            }
            HStack(alignment: .bottom, spacing: Space.s1) {
                if onAttach != nil || onToggleWhisper != nil {
                    Button { onNudge?() } label: { Image(systemName: "hand.wave") }
                        .buttonStyle(IconButtonStyle())
                        .disabled(onNudge == nil)
                        .help("Nudge (⌃⌘N)")
                        .accessibilityLabel("Nudge")
                }
                if let onAttach {
                    Button(action: onAttach) { Image(systemName: "paperclip") }
                        .buttonStyle(IconButtonStyle())
                        .help("Attach File… (⇧⌘A)")
                        .accessibilityLabel("Attach File")
                }
                TextField(isWhisper ? "Whisper…" : placeholder, text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13 * textScale))
                    .italic(isWhisper)
                    .lineLimit(1...6)
                    .focused($focused)
                    .onSubmit(onSend)
                    .onKeyPress(.escape) {
                        guard isEditing, let onCancelEdit else { return .ignored }
                        onCancelEdit()
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        guard draft.isEmpty, let onEditLast else { return .ignored }
                        onEditLast()
                        return .handled
                    }
                    .padding(.horizontal, Space.s1)
                    .padding(.vertical, 6)
                    .frame(minHeight: 30)
                if let onToggleWhisper {
                    Button(action: onToggleWhisper) { Image(systemName: isWhisper ? "moon.fill" : "moon") }
                        .buttonStyle(IconButtonStyle(isOn: isWhisper))
                        .help(isWhisper ? "Whisper Mode is on (⌃⌘W)" : "Whisper Mode (⌃⌘W)")
                        .accessibilityLabel("Whisper Mode")
                        .accessibilityAddTraits(isWhisper ? .isSelected : [])
                }
                Button(action: onSend) { Image(systemName: isEditing ? "checkmark" : "arrow.up") }
                    .buttonStyle(IconButtonStyle(variant: .accent))
                    .arcAnchor(arcKey ?? "send", in: arcs)
                    .disabled(!canSend)
                    .keyboardShortcut(.defaultAction)
                    .help(isEditing ? "Save edit" : "Send")
                    .accessibilityLabel(isEditing ? "Save Edit" : "Send")
            }
            .padding(3)
            .frame(minHeight: 38)
            .glassSurface(in: RoundedRectangle(cornerRadius: 19, style: .continuous), weight: .strong)
            .modifier(WhisperRim(active: isWhisper))
        }
        .padding(.horizontal, Space.s4)
        .padding(.top, Space.s2)
        .padding(.bottom, Space.s3)
        .animation(Motion.reveal, value: isWhisper)
        .animation(Motion.quick, value: isEditing)
        .onAppear { focused = true }
        .onChange(of: isEditing) { _, editing in if editing { focused = true } }
    }
}

private struct WhisperRim: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        if active {
            content.prismRim(RoundedRectangle(cornerRadius: 19, style: .continuous))
        } else {
            content
        }
    }
}

// MARK: - Live

/// The other person's words as they type them, in Live.
private struct LiveDraftBubble: View {
    let text: String
    @Environment(\.messageTextScale) private var textScale

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Space.s1) {
                Text(text)
                    .font(.irisBody(scale: textScale))
                    .lineSpacing(3 * textScale)
                    .padding(.horizontal, Space.s3)
                    .padding(.vertical, Space.s2)
                    .bubble(fromMe: false)
                    .opacity(0.75)
                Label("live", systemImage: "dot.radiowaves.left.and.right")
                    .font(.irisCaption)
                    .foregroundStyle(.tint)
                    .padding(.horizontal, Space.s1)
            }
            .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in min(width * 0.72, 440) }
            Spacer(minLength: 0)
        }
        .padding(.top, Space.s4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Typing live: \(text)")
    }
}

// MARK: - Device info

/// Conversation › Device Info (⌘I): who this Mac is and how it's connected.
private struct DeviceInfoView: View {
    let contact: Contact
    let presence: PeerPresence?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(contact.displayName).font(.irisTitle)
                Text(String(contact.peerID.prefix(8)))
                    .font(.irisMonoCaption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Grid(alignment: .leading, horizontalSpacing: Space.s4, verticalSpacing: Space.s2) {
                GridRow {
                    label("Status")
                    HStack(spacing: Space.s2) {
                        PresenceDot(online: presence != nil)
                        Text(presence == nil ? "Offline" : "Online")
                    }
                }
                if let presence {
                    GridRow {
                        label("Latency")
                        HStack(spacing: Space.s2) {
                            SignalBars(latency: presence.latency, online: true)
                            Text(presence.latency.map { "\(Int(($0 * 1000).rounded())) ms" } ?? "Measuring…")
                                .monospacedDigit()
                        }
                    }
                }
                GridRow {
                    label("Security")
                    Text(contact.pendingPublicKey != nil ? "New key, not verified"
                         : contact.trust == .verified ? "Verified" : "Not verified")
                        .foregroundStyle(contact.pendingPublicKey != nil ? AnyShapeStyle(Palette.danger)
                                                                         : AnyShapeStyle(.primary))
                }
                if let address = contact.lastKnownAddress {
                    GridRow {
                        label("Address")
                        Text(address).font(.irisMonoBody).textSelection(.enabled)
                    }
                }
                if let name = contact.deviceName, name != contact.displayName {
                    GridRow {
                        label("Calls itself")
                        Text(name)
                    }
                }
            }
            .font(.irisCallout)
        }
        .padding(Space.s4)
        .frame(width: 280, alignment: .leading)
    }

    private func label(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
    }
}
