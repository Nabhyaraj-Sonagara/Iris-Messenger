import SwiftUI
import SwiftData

/// The conversation detail view: chat bubbles, the whisper/nudge input bar,
/// and the live signal-strength indicator in the toolbar.
struct ChatView: View {
    let mac: String

    @Environment(LanLinkViewModel.self) private var viewModel
    @Query private var messages: [Message]
    @Query private var contactMatches: [Contact]

    @State private var draft = ""
    @State private var whisperMode = false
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

    private var title: String {
        contact?.displayName ?? presence?.name ?? "Device \(mac)"
    }

    var body: some View {
        VStack(spacing: 0) {
            messageList
            Divider()
            inputBar
        }
        .navigationTitle(title)
        .navigationSubtitle("\(mac) · \(isOnline ? "Online" : "Offline")")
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
            }
            .padding(12)
        }
        .defaultScrollAnchor(.bottom)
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
                        .foregroundStyle(canSend ? Color.accentColor : Color.secondary)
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
        .padding(10)
        .background(.bar)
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
