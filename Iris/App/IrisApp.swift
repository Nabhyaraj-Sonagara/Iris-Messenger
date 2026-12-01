import SwiftUI
import SwiftData

private struct LocalDeviceIDKey: EnvironmentKey {
    static let defaultValue = ""
}

extension EnvironmentValues {
    /// This Mac's device ID; views compare it with `Message.senderID`.
    var localDeviceID: String {
        get { self[LocalDeviceIDKey.self] }
        set { self[LocalDeviceIDKey.self] = newValue }
    }
}

@main
struct IrisApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var app = AppModel()
    @State private var theme = ThemeManager()
    @State private var updater = Updater()
    @State private var drops = GlassDrops()

    var body: some Scene {
        WindowGroup {
            RootView(app: app, drops: drops)
                .irisTheme(theme)
                .environment(theme)
                .environment(updater)
                .frame(minWidth: 720, minHeight: 460)
                .task {
                    appDelegate.app = app
                    app.updater = updater
                    await app.boot()
                }
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Iris") { showAbout() }
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
            }
            CommandGroup(replacing: .newItem) {
                Button("Add Device…") { viewModel?.showingAddDevice = true }
                    .keyboardShortcut("n", modifiers: .command)
                    .disabled(viewModel == nil)
                Button("New Group…") { viewModel?.activeSheet = .groupComposer }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(viewModel == nil)
                Button("New Private Room…") { viewModel?.activeSheet = .roomComposer(durationSeconds: nil) }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                    .disabled(viewModel == nil)
            }
            CommandGroup(after: .textEditing) {
                Button("Command Palette") { viewModel?.paletteVisible.toggle() }
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(viewModel == nil)
            }
            SidebarCommands()
            CommandGroup(after: .sidebar) {
                Menu("Text Size") {
                    Button("Bigger") { theme.bigger() }
                        .keyboardShortcut("+", modifiers: .command)
                        .disabled(!theme.canGrow)
                    Button("Smaller") { theme.smaller() }
                        .keyboardShortcut("-", modifiers: .command)
                        .disabled(!theme.canShrink)
                    Button("Default") { theme.resetTextSize() }
                        .keyboardShortcut("0", modifiers: .command)
                }
            }
            ConversationCommands(viewModel: viewModel)
            CommandMenu("Room") {
                Button("Leave Room") {
                    if let places = app.services?.places { Task { await places.leave() } }
                }
                .disabled(app.services?.places.isInside != true)
                Button("Past Places…") { viewModel?.showingPastPlaces = true }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(viewModel == nil)
            }
        }

        Settings {
            SettingsView()
                .irisTheme(theme)
                .environment(theme)
                .environment(updater)
        }

        MenuBarExtra {
            MenuBarContentView(app: app)
                .irisTheme(theme)
        } label: {
            Image(systemName: app.services?.viewModel.activeNudge == nil
                  ? "bubble.left.and.bubble.right" : "hand.wave")
                .symbolEffect(.bounce.up, options: .repeat(3),
                              value: app.services?.viewModel.nudgePulse ?? 0)
        }
        .menuBarExtraStyle(.window)
    }

    private var viewModel: IrisViewModel? { app.services?.viewModel }

    private func showAbout() {
        var credits = "End-to-end encrypted, local network only."
        if let id = app.services?.identity.shortID { credits = "Your ID: \(id)\n" + credits }
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(string: credits,
                                         attributes: [.font: NSFont.systemFont(ofSize: 11)])
        ])
        NSApp.activate()
    }
}

/// Switches on the startup phase.
struct RootView: View {
    let app: AppModel
    let drops: GlassDrops
    @Environment(ThemeManager.self) private var theme

    var body: some View {
        switch app.phase {
        case .starting:
            VStack(spacing: Space.s4) {
                IrisMark(size: 72)
                ProgressView().controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.surface)
        case .failed(let kind):
            RecoveryView(app: app, kind: kind)
        case .running(let services):
            ContentView()
                .environment(services.viewModel)
                .environment(services.router)
                .environment(services.places)
                .task { drops.attach(viewModel: services.viewModel, places: services.places, theme: theme) }
                .environment(\.localDeviceID, services.identity.deviceID)
                .modelContainer(services.container)
        }
    }
}

/// The Conversation menu: every toolbar and composer action, with its
/// shortcut, acting on the open chat.
private struct ConversationCommands: Commands {
    let viewModel: IrisViewModel?

    private var conversationID: UUID? {
        guard let viewModel, viewModel.canMessageSelection else { return nil }
        return viewModel.selectedConversationID
    }

    var body: some Commands {
        CommandMenu("Conversation") {
            Button("Attach File…") { viewModel?.filePickerRequest += 1 }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(conversationID == nil)
            Button("Nudge") {
                if let conversationID { viewModel?.sendNudge(in: conversationID) }
            }
            .keyboardShortcut("n", modifiers: [.command, .control])
            .disabled(conversationID == nil)
            Toggle("Whisper Mode", isOn: Binding(
                get: { conversationID.map { viewModel?.isWhispering(in: $0) ?? false } ?? false },
                set: { _ in if let conversationID { viewModel?.toggleWhisper(in: conversationID) } }))
                .keyboardShortcut("w", modifiers: [.command, .control])
                .disabled(conversationID == nil)
            Toggle("Live", isOn: Binding(
                get: { conversationID.map { viewModel?.liveMine.contains($0) ?? false } ?? false },
                set: { _ in if let conversationID { viewModel?.toggleLive(in: conversationID) } }))
                .keyboardShortcut("l", modifiers: [.command, .control])
                .disabled(conversationID.map {
                    !(viewModel?.canGoLive($0) ?? false) && !(viewModel?.liveMine.contains($0) ?? false)
                } ?? true)
            Divider()
            Button("Device Info") { viewModel?.deviceInfoRequest += 1 }
                .keyboardShortcut("i", modifiers: .command)
                .disabled(viewModel?.selectedConversation == nil)
            Button("Encryption Details…") {
                if let contact = viewModel?.selectedContact { viewModel?.verify(deviceID: contact.deviceID) }
            }
            .keyboardShortcut("e", modifiers: [.command, .option])
            .disabled(viewModel?.selectedContact == nil)
            Button("Rename Device…") { viewModel?.renameTarget = viewModel?.selectedContact }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(viewModel?.selectedContact == nil)
        }
    }
}

/// Compact status popover behind the menu bar icon.
struct MenuBarContentView: View {
    let app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            if let services = app.services {
                let viewModel = services.viewModel
                HStack(spacing: 10) {
                    IrisMark(size: 28)
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text("This Mac · \(viewModel.localName)").font(.irisHeadline).lineLimit(1)
                        Text(viewModel.yourID)
                            .font(.irisMonoCaption)
                            .foregroundStyle(.secondary)
                    }
                }
                Rectangle().fill(Palette.hairline).frame(height: 1)
                let peers = viewModel.presence.values.sorted { ($0.name ?? "") < ($1.name ?? "") }
                SectionLabel(peers.isEmpty ? "No Macs nearby" : "Nearby")
                ForEach(peers) { peer in
                    HStack(spacing: 10) {
                        PresenceDot(online: true)
                        Text(peer.name ?? String(peer.peerID.prefix(8)))
                            .font(.irisCallout)
                            .lineLimit(1)
                        Spacer()
                        if let latency = peer.latency {
                            Text("\(Int((latency * 1000).rounded())) ms")
                                .font(.irisCaption)
                                .monospacedDigit()
                                .foregroundStyle(Palette.inkFaint)
                        }
                    }
                }
            } else {
                Text("Starting…").font(.irisCallout).foregroundStyle(.secondary)
            }
            Rectangle().fill(Palette.hairline).frame(height: 1)
            HStack {
                Button("Open Iris") {
                    NSApp.activate()
                    NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
                }
                .buttonStyle(.borderedProminent)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(Space.s4)
        .frame(width: 260)
    }
}
