import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// The conversation detail view: chat bubbles, the attach/whisper/nudge
/// input bar floating on glass, live typing indicator, drag-and-drop file
/// sending, and the signal-strength indicator in the toolbar.
struct ChatView: View {
    let mac: String

    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(ThemeManager.self) private var theme
    @Query private var messages: [Message]
    @Query private var contactMatches: [Contact]

    @State private var draft = ""
    @State private var whisperMode = false
    @State private var showingFileImporter = false
    @State private var isDropTargeted = false
    @FocusState private var inputFocused: Bool

    init(mac: String) {
        self.mac = mac
        _messages = Query(filter: #Predicate<Message> { $0.peerMAC == mac },
                          sort: \Message.timestamp)
        _contactMatches = Query(filter: #Predicate<Contact> { $0.macAddress == mac })
    }

    private var contact: Contact? { contactMatches.first }
    private var presence: PeerPresence? { viewModel.presence[mac] }
    private var isOnline: Bool { presence?.isOnline == true }
    private var isPeerTyping: Bool { viewModel.typingPeers.contains(mac) }

    private var title: String {
        contact?.displayName ?? presence?.name ?? "Device \(mac)"
    }

    private var subtitle: String {
        isPeerTyping ? "typing…" : "\(mac) · \(isOnline ? "Online" : "Offline")"
    }

    var body: some View {
        messageList
            .safeAreaInset(edge: .bottom, spacing: 0) { inputBar }
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            .toolbar {
                if viewModel.trustWarnings.contains(mac) {
                    ToolbarItem(placement: .primaryAction) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .foregroundStyle(.red)
                            .help("This device's encryption key changed since you first talked to it. It may not be the same machine.")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    SignalStrengthView(presence: presence)
                }
            }
            .onAppear { inputFocused = true }
            .onChange(of: draft) { _, newValue in
                viewModel.draftChanged(newValue, for: mac)
            }
            .fileImporter(isPresented: $showingFileImporter,
                          allowedContentTypes: [.item],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    viewModel.sendFiles(urls, whisper: whisperMode, to: mac)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                viewModel.sendFiles(urls, whisper: whisperMode, to: mac)
                return true
            } isTargeted: { isDropTargeted = $0 }
            .overlay { dropOverlay }
    }

    // MARK: - Messages

    private var messageList: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                if messages.isEmpty {
                    emptyState
                        .padding(.top, 80)
                }
                ForEach(messages) { message in
                    MessageBubbleView(message: message)
                }
                if isPeerTyping {
                    TypingIndicatorBubble()
                }
            }
            .padding(12)
        }
        .defaultScrollAnchor(.bottom)
        .animation(.easeInOut(duration: 0.2), value: isPeerTyping)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Messages are end-to-end encrypted.\nOnly this Mac and \(title) can read them.")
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
            HStack(spacing: 10) {
                // "Nudge" — summon the other Mac without sending text:
                // bounces their menu bar + Dock icon and plays a soft tap.
                Button {
                    viewModel.sendNudge(to: mac)
                } label: {
                    Image(systemName: "hand.wave.fill")
                }
                .buttonStyle(.borderless)
                .disabled(!isOnline)
                .help("Nudge — bounce their menu bar icon to get their attention")

                // Attach: any file up to 100 MB, encrypted like messages.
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
        viewModel.sendMessage(draft, whisper: whisperMode, to: mac)
        draft = ""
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
