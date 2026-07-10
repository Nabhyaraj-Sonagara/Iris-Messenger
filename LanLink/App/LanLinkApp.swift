import SwiftUI
import SwiftData

@main
struct LanLinkApp: App {

    private let container: ModelContainer
    @State private var viewModel: LanLinkViewModel
    @State private var theme: ThemeManager

    init() {
        do {
            container = try ModelContainer(for: Contact.self, Message.self)
        } catch {
            fatalError("Failed to create SwiftData container: \(error)")
        }
        // App.init is nonisolated; the main context, the view model and the
        // theme manager are MainActor-bound. App startup runs on the main
        // thread, so this assumption is sound.
        let container = self.container
        let (vm, themeManager) = MainActor.assumeIsolated {
            (LanLinkViewModel(network: NetworkManager(),
                              context: container.mainContext),
             ThemeManager())
        }
        _viewModel = State(initialValue: vm)
        _theme = State(initialValue: themeManager)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(viewModel)
                .environment(theme)
                .frame(minWidth: 720, minHeight: 460)
        }
        .modelContainer(container)
        .windowToolbarStyle(.unified)

        // Appearance customization lives in the standard Settings window (⌘,).
        Settings {
            SettingsView()
                .environment(theme)
        }

        // The menu bar presence — the receiving half of "Nudge". When one
        // arrives, `nudgePulse` re-fires the bounce symbol effect AND the
        // icon swaps to a waving hand for the banner's lifetime. The swap
        // guarantees a visible change even in contexts where the status bar
        // doesn't animate symbol effects; the Dock bounce and marimba-style
        // tap fire from the view model at the same moment.
        MenuBarExtra {
            MenuBarContentView()
                .environment(viewModel)
        } label: {
            Image(systemName: viewModel.activeNudge == nil
                  ? "dot.radiowaves.left.and.right"
                  : "hand.wave.fill")
                .symbolEffect(.bounce.up, options: .repeat(3), value: viewModel.nudgePulse)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Compact status popover behind the menu bar icon.
struct MenuBarContentView: View {
    @Environment(LanLinkViewModel.self) private var viewModel

    private var onlinePeers: [PeerPresence] {
        viewModel.presence.values.sorted { $0.mac < $1.mac }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("LanLink", systemImage: "dot.radiowaves.left.and.right")
                .font(.headline)

            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.localName)
                    .font(.subheadline)
                Text(viewModel.localMAC)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Divider()

            if onlinePeers.isEmpty {
                Text("No peers online")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(onlinePeers) { peer in
                    HStack(spacing: 8) {
                        StatusDot(isOnline: true)
                        Text(viewModel.displayName(for: peer.mac))
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        if let latency = peer.latency {
                            Text("\(Int(latency * 1000)) ms")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }

            Divider()

            Button("Quit LanLink") {
                NSApplication.shared.terminate(nil)
            }
            .font(.caption)
        }
        .padding(12)
        .frame(width: 240)
    }
}
