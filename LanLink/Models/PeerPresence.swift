import Foundation

/// Live (non-persisted) presence state for one peer, produced by
/// `NetworkManager` and consumed by the UI on the main thread.
///
/// A peer is "online" if it is currently visible via Bonjour discovery
/// or has an established encrypted session. Peers absent from the
/// presence map are offline (gray dot).
struct PeerPresence: Identifiable, Hashable {
    /// Normalized MAC address — the peer's identity.
    let mac: String

    /// Bonjour-advertised device name, if known.
    var name: String?

    var isOnline: Bool

    /// Smoothed round-trip latency in seconds, measured by the encrypted
    /// heartbeat. `nil` until the first ping/pong completes. Drives the
    /// 1–3 bar signal-strength indicator in the chat toolbar.
    var latency: TimeInterval?

    var id: String { mac }

    /// Maps latency to the Wi-Fi symbol's variable value (0...1).
    /// < 40 ms → full bars, < 120 ms → two bars, otherwise one bar.
    var signalLevel: Double {
        guard isOnline else { return 0 }
        guard let latency else { return 0.33 }
        if latency < 0.040 { return 1.0 }
        if latency < 0.120 { return 0.66 }
        return 0.33
    }
}
