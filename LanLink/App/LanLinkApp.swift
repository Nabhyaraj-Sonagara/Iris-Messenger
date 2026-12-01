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
struct LanLinkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var app = AppModel()
    @State private var theme = ThemeManager()
    @State private var updater = Updater()

    var body: some Scene {
        WindowGroup {
            RootView(app: app)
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
                Button("About LanLink") { showAbout() }
            }
            CommandGroup(after: .textEditing) {
                Button("Command Palette") { app.services?.viewModel.paletteVisible.toggle() }
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(app.services == nil)
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
            }
        }

        Settings {
            SettingsView()
                .environment(theme)
                .environment(updater)
        }

        MenuBarExtra {
            MenuBarContentView(app: app)
        } label: {
            Image(systemName: app.services?.viewModel.activeNudge == nil
                  ? "bubble.left.and.bubble.right" : "hand.wave.fill")
                .symbolEffect(.bounce.up, options: .repeat(3),
                              value: app.services?.viewModel.nudgePulse ?? 0)
        }
        .menuBarExtraStyle(.window)
    }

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

    var body: some View {
        switch app.phase {
        case .starting:
            VStack(spacing: 16) {
                AppIconView(size: 96)
                ProgressView().controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let kind):
            RecoveryView(app: app, kind: kind)
        case .running(let services):
            ContentView()
                .environment(services.viewModel)
                .environment(services.router)
                .environment(\.localDeviceID, services.identity.deviceID)
                .modelContainer(services.container)
        }
    }
}

/// Compact status popover behind the menu bar icon.
struct MenuBarContentView: View {
    let app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let services = app.services {
                let viewModel = services.viewModel
                HStack(spacing: 10) {
                    AvatarView(kind: .person(name: viewModel.localName), key: viewModel.localDeviceID, size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(viewModel.localName).font(.headline).lineLimit(1)
                        Text("ID \(viewModel.yourID)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                Divider()
                let peers = viewModel.presence.values.sorted { ($0.name ?? "") < ($1.name ?? "") }
                Text(peers.isEmpty ? "No Macs nearby" : "Nearby")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(peers) { peer in
                    HStack(spacing: 8) {
                        AvatarView(kind: .person(name: peer.name ?? "Mac"), key: peer.peerID, size: 22,
                                   isOnline: peer.state == .connected)
                        Text(peer.name ?? "Unnamed Mac").lineLimit(1)
                        Spacer()
                        if let latency = peer.latency {
                            Text("\(Int(latency * 1000)) ms")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            } else {
                Text("Starting…").foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Button("Open LanLink") {
                    NSApp.activate()
                    NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
                }
                .buttonStyle(.borderedProminent)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 260)
    }
}
