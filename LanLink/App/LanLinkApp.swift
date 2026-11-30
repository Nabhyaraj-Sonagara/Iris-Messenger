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
                  ? "dot.radiowaves.left.and.right" : "hand.wave.fill")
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
            ProgressView("Starting LanLink…")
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
        VStack(alignment: .leading, spacing: 10) {
            Label("LanLink", systemImage: "dot.radiowaves.left.and.right")
                .font(.headline)
            if let services = app.services {
                let viewModel = services.viewModel
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.localName).font(.subheadline)
                    Text("Your ID: \(viewModel.yourID)")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Divider()
                let peers = viewModel.presence.values.sorted { $0.peerID < $1.peerID }
                if peers.isEmpty {
                    Text("No peers online").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(peers) { peer in
                        HStack(spacing: 8) {
                            StatusDot(isOnline: true)
                            Text(peer.name ?? "Unnamed Mac").font(.caption).lineLimit(1)
                            Spacer()
                            if let latency = peer.latency {
                                Text("\(Int(latency * 1000)) ms")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            } else {
                Text("Starting…").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            Button("Quit LanLink") { NSApplication.shared.terminate(nil) }
                .font(.caption)
        }
        .padding(12)
        .frame(width: 240)
    }
}
