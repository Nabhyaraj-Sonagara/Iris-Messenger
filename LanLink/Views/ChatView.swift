import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// The conversation detail view: chat bubbles, the attach/whisper/nudge
/// input bar floating on glass, live typing indicator, drag-and-drop file
/// sending, and the signal-strength indicator in the toolbar.
struct ChatView: View {
    let conversationID: UUID

    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(ThemeManager.self) private var theme
    @Environment(\.localDeviceID) private var localDeviceID
    @Query private var rawMessages: [Message]
    @Query private var conversationMatches: [Conversation]
    @Query private var contacts: [Contact]

    @State private var draft = ""
    @State private var whisperMode = false
    @State private var showingFileImporter = false
    @State private var showingGroupInfo = false
    @State private var isDropTargeted = false
    @FocusState private var inputFocused: Bool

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

    private var title: String {
        conversation.map { viewModel.title(of: $0) } ?? "Chat"
    }

    private var subtitle: String {
        if !typingNames.isEmpty { return "\(typingNames.joined(separator: ", ")) typing…" }
        if isReadOnly { return "You're no longer in this group" }
        if let conversation, conversation.isGroup {
            return "\(conversation.memberIDs.count) members"
        }
        let verified = peerContact?.trust == .verified ? "Verified · " : ""
        return verified + (isOnline ? "Online" : "Offline")
    }

    var body: some View {
        messageList
            .safeAreaInset(edge: .top, spacing: 0) { keyBanners }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isReadOnly { readOnlyBar } else { inputBar }
            }
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            .toolbar {
                if let peerDeviceID {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            viewModel.verify(deviceID: peerDeviceID)
                        } label: {
                            Image(systemName: peerContact?.trust == .verified
                                  ? "checkmark.shield.fill" : "shield")
                        }
                        .help("Verify this Mac with a safety code (/verify)")
                    }
                }
                if isGroup {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showingGroupInfo = true } label: { Image(systemName: "info.circle") }
                            .help("Group members")
                    }
                } else {
                    ToolbarItem(placement: .primaryAction) {
                        SignalStrengthView(presence: presence)
                    }
                }
            }
            .sheet(isPresented: $showingGroupInfo) {
                if let conversation { GroupInfoView(group: conversation) }
            }
            .onAppear { inputFocused = true }
            .onChange(of: viewModel.filePickerRequest) { _, _ in showingFileImporter = true }
            .onChange(of: draft) { _, newValue in
                viewModel.draftChanged(newValue, in: conversationID)
            }
            .fileImporter(isPresented: $showingFileImporter,
                          allowedContentTypes: [.item],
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

    @ViewBuilder
    private var keyBanners: some View {
        if !pendingKeyContacts.isEmpty {
            VStack(spacing: 4) {
                ForEach(pendingKeyContacts) { contact in
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.orange)
                        Text("\(contact.displayName) may have a new key. Run /verify to check.")
                            .font(.callout)
                        Spacer()
                        Button("Verify") { viewModel.verify(deviceID: contact.deviceID) }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.orange.opacity(0.12))
        }
    }

    private var readOnlyBar: some View {
        Text("This group is read-only. You keep what you already received.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(12)
            .background(.bar)
    }

    // MARK: - Messages

    private var messageList: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                if messages.isEmpty {
                    emptyState
                        .padding(.top, 80)
                }
                ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                    MessageBubbleView(message: message,
                                      isGroup: isGroup,
                                      showsSender: isGroup && message.senderID != localDeviceID
                                          && (index == 0 || messages[index - 1].senderID != message.senderID
                                              || messages[index - 1].isSystem))
                }
                if !typingNames.isEmpty {
                    TypingIndicatorBubble()
                }
            }
            .padding(12)
        }
        .defaultScrollAnchor(.bottom)
        .animation(.easeInOut(duration: 0.2), value: typingNames)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(isGroup ? "Messages are end-to-end encrypted to each member." : "Messages are end-to-end encrypted.\nOnly this Mac and \(title) can read them.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text("Drop a file anywhere here to send it.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: - Input bar

    private var inputBar: some View {
        VStack(spacing: 4) {
            if draft.hasPrefix("/") {
                SlashSuggestionsView(draft: draft, context: viewModel.commandContext())
            }
            HStack(spacing: 10) {
                // "Nudge" — summon the other Mac without sending text:
                // bounces their menu bar + Dock icon and plays a soft tap.
                Button {
                    viewModel.sendNudge(in: conversationID)
                } label: {
                    Image(systemName: "hand.wave.fill")
                }
                .buttonStyle(.borderless)
                .disabled(!isOnline)
                .help("Nudge — bounce their menu bar icon to get their attention")

                // Attach: up to 100 MB (25 MB in groups), encrypted like messages.
                Button {
                    showingFileImporter = true
                } label: {
                    Image(systemName: "paperclip")
                }
                .buttonStyle(.borderless)
                .help("Send a file — or drop one anywhere in the chat")

                // Whisper Mode toggle: the message arrives blurred and the
                // receiver must hover over the bubble to reveal it.
                Toggle(isOn: $whisperMode) {
                    Image(systemName: whisperMode ? "moon.fill" : "moon")
                }
                .toggleStyle(.button)
                .buttonStyle(.borderless)
                .tint(.indigo)
                .help("Whisper Mode — the receiver must hover to reveal the message")

                TextField(whisperMode ? "Whisper…" : "Message", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...4)
                    .focused($inputFocused)
                    .onSubmit(send)

                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(canSend ? theme.bubbleTheme.accent : Color.secondary)
                }
                .buttonStyle(.borderless)
                .disabled(!canSend)
                .keyboardShortcut(.defaultAction)
            }

            if whisperMode {
                Text("Whisper Mode on — they'll need to hover over the bubble to read this.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous),
                     enabled: theme.glassEnabled)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var dropOverlay: some View {
        if isDropTargeted {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(theme.bubbleTheme.accent,
                              style: StrokeStyle(lineWidth: 2, dash: [8]))
                .background(theme.bubbleTheme.accent.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    Label("Drop to send", systemImage: "paperclip")
                        .font(.title3.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .liquidGlass(in: Capsule(), enabled: theme.glassEnabled)
                }
                .padding(10)
                .allowsHitTesting(false)
        }
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard canSend else { return }
        let line = draft
        draft = ""
        if line.hasPrefix("/"), viewModel.runSlashLine(line) { return }
        viewModel.send(line, whisper: whisperMode, in: conversationID)
    }
}

/// The classic three-dot "peer is typing" bubble, pulsing in sequence.
struct TypingIndicatorBubble: View {
    @State private var animating = false

    var body: some View {
        HStack {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(.secondary)
                        .frame(width: 6, height: 6)
                        .opacity(animating ? 1 : 0.25)
                        .animation(.easeInOut(duration: 0.5)
                            .repeatForever(autoreverses: true)
                            .delay(Double(index) * 0.18),
                            value: animating)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Spacer(minLength: 60)
        }
        .onAppear { animating = true }
        .accessibilityLabel("Typing")
    }
}
