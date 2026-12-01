import SwiftUI
import SwiftData

/// Root layout: the conversation fills the window as the content layer
/// and the sidebar floats above it (macOS 26 draws it as Liquid Glass).
/// Toasts and the command palette float on glass too.
struct ContentView: View {
    @Environment(IrisViewModel.self) private var viewModel
    @Environment(ThemeManager.self) private var theme
    @Environment(\.openSettings) private var openSettings

    @State private var renameText = ""

    var body: some View {
        @Bindable var viewModel = viewModel

        NavigationSplitView {
            SidebarView(selection: $viewModel.selectedConversationID)
                .navigationSplitViewColumnWidth(min: 220, ideal: 248, max: 340)
        } detail: {
            Group {
                if let id = viewModel.selectedConversationID {
                    // `.id(id)` resets the chat's local state (draft) when
                    // switching conversations.
                    if viewModel.rooms.rooms[id] != nil {
                        RoomChatView(roomID: id).id(id)
                    } else {
                        ChatView(conversationID: id).id(id)
                    }
                } else {
                    WelcomeView()
                }
            }
            .surfaceBackground()
        }
        .environment(\.messageTextScale, theme.textScale)
        .overlay(alignment: .top) { toasts }
        .overlay {
            if viewModel.paletteVisible {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.12)
                        .ignoresSafeArea()
                        .onTapGesture { viewModel.paletteVisible = false }
                    CommandPaletteView()
                        .padding(.top, 72)
                        .transition(.opacity.combined(with: .offset(y: -6)))
                }
            }
        }
        .animation(Motion.standard, value: viewModel.paletteVisible)
        .sheet(item: $viewModel.activeSheet) { sheet in
            switch sheet {
            case .groupComposer:
                ConversationComposerView()
            case .roomComposer(let seconds):
                RoomComposerView(initialDuration: seconds)
            case .requests:
                RequestsView()
            case .chooseContact:
                ChooseContactView()
            case .settings, .filePicker, .verify:
                EmptyView()
            }
        }
        .sheet(isPresented: $viewModel.showingAddDevice) { AddDeviceView() }
        .onChange(of: viewModel.activeSheet) { _, sheet in
            if sheet == .settings {
                viewModel.activeSheet = nil
                openSettings()
            }
        }
        .sheet(isPresented: Binding(get: { viewModel.verifySheetPeerID != nil },
                                    set: { if !$0 { viewModel.verifySheetPeerID = nil } })) {
            if let peerID = viewModel.verifySheetPeerID {
                VerifyView(peerID: peerID)
            }
        }
        .alert("Rename Device", isPresented: Binding(get: { viewModel.renameTarget != nil },
                                                     set: { if !$0 { viewModel.renameTarget = nil } })) {
            TextField("Name", text: $renameText, prompt: Text("Lena's MacBook"))
            Button("Rename") {
                if let target = viewModel.renameTarget { viewModel.rename(target, to: renameText) }
                viewModel.renameTarget = nil
            }
            Button("Cancel", role: .cancel) { viewModel.renameTarget = nil }
        } message: {
            Text("Choose a name for this Mac. Only you see it.")
        }
        .onChange(of: viewModel.renameTarget) { _, target in renameText = target?.alias ?? "" }
        .animation(Motion.reveal, value: viewModel.activeNudge)
        .animation(Motion.reveal, value: viewModel.errorBanner)
    }

    private var toasts: some View {
        VStack(spacing: Space.s2) {
            if let nudge = viewModel.activeNudge {
                Toast(text: nudge, systemImage: "hand.wave")
            }
            if let error = viewModel.errorBanner {
                Toast(text: error, systemImage: "exclamationmark.circle.fill", isError: true)
            }
        }
        .padding(.top, Space.s3)
    }
}

/// Shown when nothing is selected: the mark, the promise, what's nearby.
struct WelcomeView: View {
    @Environment(IrisViewModel.self) private var viewModel

    private var nearbyCount: Int { viewModel.presence.count }

    var body: some View {
        VStack(spacing: Space.s4) {
            Wordmark(markSize: 64)
            Text("Say it across the room")
                .serif(.display)
                .foregroundStyle(.secondary)
            Text("Private messages between Macs on the same network. End-to-end encrypted, with no accounts and no cloud.")
                .font(.irisCallout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            Text(nearbyCount == 0 ? "Looking for nearby Macs…"
                 : "\(nearbyCount) Mac\(nearbyCount == 1 ? "" : "s") nearby. Choose one in the sidebar.")
                .font(.irisCaption)
                .foregroundStyle(Palette.inkFaint)
                .padding(.top, Space.s2)
            Text("Press ⌘K to search chats and commands.")
                .font(.irisCaption)
                .foregroundStyle(Palette.inkFaint)
        }
        .padding(Space.s8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shown when a command's name argument is missing or ambiguous: opens
/// the chosen contact's chat so the command can be run there.
struct ChooseContactView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(IrisViewModel.self) private var viewModel
    @Environment(\.localDeviceID) private var localDeviceID
    @Query(sort: \Contact.createdAt) private var contacts: [Contact]

    var body: some View {
        SheetScaffold(title: "Which contact?", width: 340) {
            List(contacts.filter { !$0.isRequest }) { contact in
                Button {
                    viewModel.selectedConversationID = Conversation.directID(localDeviceID, contact.deviceID)
                    dismiss()
                } label: {
                    HStack(spacing: 10) {
                        PresenceDot(online: viewModel.isOnline(deviceID: contact.deviceID))
                        Text(contact.displayName)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(height: 260)
        } actions: {
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
    }
}
