import SwiftUI

/// Root layout: native macOS sidebar + detail split view, with a transient
/// nudge banner floating over the top edge.
struct ContentView: View {
    @Environment(LanLinkViewModel.self) private var viewModel

    var body: some View {
        @Bindable var viewModel = viewModel

        NavigationSplitView {
            SidebarView(selection: $viewModel.selectedMAC)
                .navigationSplitViewColumnWidth(min: 230, ideal: 270)
        } detail: {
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
        .overlay(alignment: .top) {
            if let banner = viewModel.activeNudge {
                Text(banner)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 6, y: 2)
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: viewModel.activeNudge)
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
