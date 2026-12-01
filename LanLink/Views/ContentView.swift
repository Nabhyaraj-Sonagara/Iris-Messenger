import SwiftUI
import SwiftData

/// Root layout: the system sidebar and the conversation, with toasts and
/// the command palette floating above on glass.
struct ContentView: View {
    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(ThemeManager.self) private var theme
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var viewModel = viewModel

        NavigationSplitView {
            SidebarView(selection: $viewModel.selectedConversationID)
                .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 360)
        } detail: {
            Group {
                if let id = viewModel.selectedConversationID {
                    // `.id(id)` resets the chat's local state (draft, whisper)
                    // when switching conversations.
                    if viewModel.rooms.rooms[id] != nil {
                        RoomChatView(roomID: id).id(id)
                    } else {
                        ChatView(conversationID: id).id(id)
                    }
                } else {
                    WelcomeView()
                }
            }
            .background { ChatBackgroundView().ignoresSafeArea() }
        }
        .overlay(alignment: .top) { toasts }
        .overlay {
            if viewModel.paletteVisible {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.12)
                        .ignoresSafeArea()
                        .onTapGesture { viewModel.paletteVisible = false }
                    CommandPaletteView()
                        .padding(.top, 72)
                        .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
                }
            }
        }
        .animation(.spring(duration: 0.28), value: viewModel.paletteVisible)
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
        .animation(.spring(duration: 0.35), value: viewModel.activeNudge)
        .animation(.spring(duration: 0.35), value: viewModel.errorBanner)
        .tint(theme.accentColor)
        .preferredColorScheme(theme.appearance.colorScheme)
    }

    private var toasts: some View {
        VStack(spacing: 8) {
            if let nudge = viewModel.activeNudge {
                Toast(text: nudge, systemImage: "hand.wave.fill")
            }
            if let error = viewModel.errorBanner {
                Toast(text: error, systemImage: "exclamationmark.triangle.fill", isError: true)
            }
        }
        .padding(.top, 12)
    }
}

/// Shown when nothing is selected: who you are and what to do next.
struct WelcomeView: View {
    @Environment(LanLinkViewModel.self) private var viewModel

    private var nearbyCount: Int { viewModel.presence.count }

    var body: some View {
        VStack(spacing: 18) {
            AppIconView(size: 112)
            VStack(spacing: 6) {
                Text("LanLink")
                    .font(.largeTitle.weight(.semibold))
                Text("Private messages between Macs on the same network.\nNo accounts, no servers, end-to-end encrypted.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 6) {
                Image(systemName: nearbyCount > 0 ? "dot.radiowaves.left.and.right" : "magnifyingglass")
                    .symbolEffect(.variableColor.iterative, options: .repeating, isActive: nearbyCount == 0)
                Text(nearbyCount == 0 ? "Looking for Macs nearby…"
                     : "\(nearbyCount) Mac\(nearbyCount == 1 ? "" : "s") nearby — pick one in the sidebar")
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            HStack(spacing: 4) {
                Text("Press")
                Text("⌘K").font(.callout.monospaced().weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                Text("to search chats and commands")
            }
            .font(.caption)
            .foregroundStyle(.tertiary)
            .padding(.top, 8)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shown when a command's name argument is missing or ambiguous: opens
/// the chosen contact's chat so the command can be run there.
struct ChooseContactView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(LanLinkViewModel.self) private var viewModel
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
                        AvatarView(kind: .person(name: contact.displayName), key: contact.deviceID, size: 26,
                                   isOnline: viewModel.isOnline(deviceID: contact.deviceID))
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
