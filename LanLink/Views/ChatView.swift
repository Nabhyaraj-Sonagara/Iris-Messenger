import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// A conversation: messages, then a floating glass composer. Drop files
/// anywhere to send them.
struct ChatView: View {
    let conversationID: UUID

    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(\.localDeviceID) private var localDeviceID
    @Query private var rawMessages: [Message]
    @Query private var conversationMatches: [Conversation]
    @Query private var contacts: [Contact]

    @State private var draft = ""
    @State private var whisperMode = false
    @State private var showingFileImporter = false
    @State private var showingGroupInfo = false
    @State private var isDropTargeted = false

    init(conversationID: UUID) {
        self.conversationID = conversationID
        _rawMessages = Query(filter: Queries.messagePredicate(conversationID))
        _conversationMatches = Query(filter: Queries.conversationPredicate(conversationID))
    }

    /// Every conversation is ordered by (lamport, senderID, id).
    private var messages: [Message] { Ordering.sorted(rawMessages) }
    private var conversation: Conversation? { conversationMatches.first }
    private var isGroup: Bool { conversation?.isGroup == true }
    private var isReadOnly: Bool { conversation?.removedSelf == true }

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
        if !typingNames.isEmpty { return "\(typingNames.joined(separator: ", ")) typing…" }
        if isReadOnly { return "You're no longer in this group" }
        if let conversation, conversation.isGroup {
            let online = conversation.memberIDs.filter { $0 != localDeviceID && viewModel.isOnline(deviceID: $0) }.count
            return "\(conversation.memberIDs.count) members · \(online) online"
        }
        let verified = peerContact?.trust == .verified ? " · Verified" : ""
        return (isOnline ? "Online" : "Offline") + verified
    }

    var body: some View {
        messageList
            .safeAreaInset(edge: .top, spacing: 0) { keyBanners }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isReadOnly { readOnlyBar } else { composer }
            }
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            .toolbar { toolbar }
            .sheet(isPresented: $showingGroupInfo) {
                if let conversation { GroupInfoView(group: conversation) }
            }
            .onChange(of: viewModel.filePickerRequest) { _, _ in showingFileImporter = true }
            .onChange(of: draft) { _, newValue in viewModel.draftChanged(newValue, in: conversationID) }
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

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let peerDeviceID {
            ToolbarItem(placement: .primaryAction) {
                SignalStrengthView(presence: presence)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    viewModel.verify(deviceID: peerDeviceID)
                } label: {
                    Label("Verify", systemImage: peerContact?.trust == .verified ? "checkmark.seal.fill" : "checkmark.seal")
                }
                .help(peerContact?.trust == .verified ? "Verified with a safety code" : "Verify this Mac with a safety code")
            }
        }
        if isGroup {
            ToolbarItem(placement: .primaryAction) {
                Button { showingGroupInfo = true } label: { Label("Members", systemImage: "person.2") }
                    .help("Group members")
            }
        }
    }

    @ViewBuilder
    private var keyBanners: some View {
        if !pendingKeyContacts.isEmpty {
            VStack(spacing: 8) {
                ForEach(pendingKeyContacts) { contact in
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .foregroundStyle(.orange)
                        Text("\(contact.displayName) may have a new key.")
                            .font(.callout)
                        Spacer(minLength: 8)
                        Button("Verify") { viewModel.verify(deviceID: contact.deviceID) }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .controlSize(.small)
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 8)
                    .frame(height: Metrics.controlHeight + 4)
                    .glassSurface(in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
    }

    private var readOnlyBar: some View {
        Label("You left this group. You keep what you already received.", systemImage: "lock")
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .frame(height: Metrics.controlHeight)
            .glassSurface(in: Capsule())
            .padding(.bottom, 16)
    }

    // MARK: - Messages

    private var messageList: some View {
        let messages = self.messages
        let rows = ChatLayout.rows(messages.map {
            ChatLayout.Entry(senderID: $0.senderID, timestamp: $0.timestamp, isSystem: $0.isSystem)
        })
        return ScrollView {
            LazyVStack(spacing: 0) {
                if messages.isEmpty {
                    emptyState.padding(.top, 100)
                }
                ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                    if let day = rows[index].dayHeader {
                        DayHeader(date: day)
                    }
                    MessageBubbleView(message: message, isGroup: isGroup,
                                      startsRun: rows[index].startsRun, endsRun: rows[index].endsRun)
                }
                if !typingNames.isEmpty {
                    TypingIndicatorBubble()
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottomLeading)))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .defaultScrollAnchor(.bottom)
        .softScrollEdges()
        .animation(.spring(duration: 0.3), value: typingNames)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            if let peerDeviceID {
                AvatarView(kind: .person(name: title), key: peerDeviceID, size: 72, isOnline: isOnline)
            } else {
                AvatarView(kind: .group, key: conversationID.uuidString, size: 72)
            }
            Text(title).font(.title2.weight(.semibold))
            Label(isGroup ? "Encrypted to each member" : "End-to-end encrypted", systemImage: "lock.fill")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("Say hello, or drop a file here to send it.")
                .font(.callout)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Composer

    private var composer: some View {
        ComposerBar(draft: $draft,
                    placeholder: whisperMode ? "Whisper" : (isGroup ? "Message \(title)" : "Message"),
                    isWhisper: whisperMode,
                    suggestions: draft.hasPrefix("/") ? viewModel.commandContext() : nil,
                    onSend: send) {
            Menu {
                Button { showingFileImporter = true } label: {
                    Label("Send a File…", systemImage: "paperclip")
                }
                Button { viewModel.sendNudge(in: conversationID) } label: {
                    Label("Nudge", systemImage: "hand.wave")
                }
                .disabled(!isOnline)
                Divider()
                Toggle(isOn: $whisperMode) {
                    Label("Whisper", systemImage: "moon")
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .semibold))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .glassCircle()
            .help("Send a file, nudge, or whisper")
        }
    }

    @ViewBuilder
    private var dropOverlay: some View {
        if isDropTargeted {
            ZStack {
                Rectangle().fill(.tint.opacity(0.06))
                Label("Drop to send", systemImage: "arrow.down.doc.fill")
                    .font(.title3.weight(.medium))
                    .padding(.horizontal, 20)
                    .frame(height: 48)
                    .glassSurface(in: Capsule())
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    private func send() {
        let line = draft
        guard !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        draft = ""
        if line.hasPrefix("/"), viewModel.runSlashLine(line) { return }
        viewModel.send(line, whisper: whisperMode, in: conversationID)
    }
}

/// The floating composer: an actions button, a glass text field, and a
/// send button that appears once there is something to send. On macOS 26
/// the three are one glass group and morph into each other.
struct ComposerBar<Leading: View>: View {
    @Binding var draft: String
    let placeholder: String
    var isWhisper = false
    /// When set, slash-command suggestions show above the field.
    var suggestions: CommandContext?
    let onSend: () -> Void
    @ViewBuilder var leading: Leading

    @Environment(ThemeManager.self) private var theme
    @FocusState private var focused: Bool

    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 8) {
            if draft.hasPrefix("/") {
                SlashSuggestionsView(draft: draft, context: suggestions)
            }
            GlassGroup(spacing: 10) {
                HStack(alignment: .bottom, spacing: 10) {
                    leading
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if isWhisper {
                            Image(systemName: "moon.fill")
                                .foregroundStyle(.indigo)
                                .transition(.scale.combined(with: .opacity))
                        }
                        TextField(placeholder, text: $draft, axis: .vertical)
                            .textFieldStyle(.plain)
                            .lineLimit(1...6)
                            .focused($focused)
                            .onSubmit(onSend)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .frame(minHeight: Metrics.controlHeight)
                    .glassSurface(in: RoundedRectangle(cornerRadius: Metrics.controlHeight / 2, style: .continuous))
                    if canSend {
                        Button(action: onSend) {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .glassCircle(tint: isWhisper ? .indigo : theme.accentColor)
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.defaultAction)
                        .help("Send")
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .animation(.spring(duration: 0.3, bounce: 0.25), value: canSend)
        .animation(.spring(duration: 0.3), value: isWhisper)
        .onAppear { focused = true }
    }
}
