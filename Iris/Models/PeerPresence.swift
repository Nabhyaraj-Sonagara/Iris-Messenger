import Foundation

enum PresenceState: String, Sendable, Hashable {
    /// A live encrypted session exists.
    case connected
    /// Visible via Bonjour, no session yet.
    case visible
}

/// Live presence for one reachable peer. Peers absent from the list are
/// offline; a peer whose session just died is left out until it proves
/// reachable again.
struct PeerPresence: Identifiable, Hashable, Sendable {
    let peerID: String
    var name: String?
    var state: PresenceState
    /// Smoothed round-trip latency from the encrypted heartbeat.
    var latency: TimeInterval? = nil
    /// The Room this Mac hosts, from its Bonjour TXT record.
    var place: PlaceAdvert? = nil

    var id: String { peerID }

    /// Wi-Fi symbol variable value: < 40 ms full, < 120 ms two bars, else one.
    var signalLevel: Double {
        guard let latency else { return 0.33 }
        if latency < 0.040 { return 1.0 }
        if latency < 0.120 { return 0.66 }
        return 0.33
    }
}
