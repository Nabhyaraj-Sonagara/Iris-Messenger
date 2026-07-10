import SwiftUI

/// Root layout: native macOS sidebar + detail split view over the user's
/// chosen chat backdrop, with transient nudge/error banners floating over
/// the top edge on glass.
struct ContentView: View {
    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(ThemeManager.self) private var theme

    var body: some View {
        @Bindable var viewModel = viewModel

        NavigationSplitView {
            SidebarView(selection: $viewModel.selectedMAC)
                .navigationSplitViewColumnWidth(min: 230, ideal: 270)
        } detail: {
            Group {
                if let mac = viewModel.selectedMAC {
                    // `.id(mac)` resets the chat's local state (draft text,
                    // whisper toggle) when switching conversations.
                    ChatView(mac: mac)
                        .id(mac)
                } else {
                    ContentUnavailableView(
                        "No Device Selected",
                        systemImage: "antenna.radiowaves.left.and.right",
                        description: Text("Pick a device from the sidebar, or wait for peers to appear on your network.")
                    )
                }
            }
            .background { ChatBackgroundView().ignoresSafeArea() }
        }
        .overlay(alignment: .top) { banners }
        .animation(.spring(duration: 0.35), value: viewModel.activeNudge)
        .animation(.spring(duration: 0.35), value: viewModel.errorBanner)
        .tint(theme.bubbleTheme.accent)
        .preferredColorScheme(theme.appearance.colorScheme)
    }

    private var banners: some View {
        VStack(spacing: 6) {
            if let banner = viewModel.activeNudge {
                Text(banner)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .liquidGlass(in: Capsule(), enabled: theme.glassEnabled)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if let error = viewModel.errorBanner {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .liquidGlass(in: Capsule(), enabled: theme.glassEnabled)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.top, 10)
    }
}

/// The classic presence dot: green = online, gray = offline.
struct StatusDot: View {
    let isOnline: Bool

    var body: some View {
        Circle()
            .fill(isOnline ? Color.green : Color.gray.opacity(0.4))
            .frame(width: 9, height: 9)
            .animation(.easeInOut(duration: 0.25), value: isOnline)
            .accessibilityLabel(isOnline ? "Online" : "Offline")
    }
}
