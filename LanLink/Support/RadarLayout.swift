import Foundation
import CoreGraphics

/// Where peers sit on the radar (Technical Plan §11). Pure, so it is tested
/// in the hostless test target.
enum RadarLayout {

    /// Distance from the centre means connection state only.
    enum Ring: Int, CaseIterable, Sendable {
        case connected = 1, visible, recent

        /// Fraction of the radar's radius.
        var radiusFraction: CGFloat { CGFloat(rawValue) / CGFloat(Ring.allCases.count + 1) * 1.25 }
    }

    static let recentWindow: TimeInterval = 24 * 3600

    /// First 4 hex characters of the peer ID as a `UInt16`, / 65536 × 360°.
    /// Stable across launches because the peer ID is.
    static func angle(peerID: String) -> Double {
        let hex = String(peerID.prefix(4))
        guard hex.count == 4, let value = UInt16(hex, radix: 16) else { return 0 }
        return Double(value) / 65536 * 360
    }

    /// Point for a peer in a square of side `size`, angle 0° at 12 o'clock,
    /// clockwise.
    static func position(peerID: String, ring: Ring, size: CGFloat) -> CGPoint {
        let radians = angle(peerID: peerID) * .pi / 180
        let radius = size / 2 * ring.radiusFraction
        return CGPoint(x: size / 2 + radius * CGFloat(sin(radians)),
                       y: size / 2 - radius * CGFloat(cos(radians)))
    }

    /// Which ring, if any: connected beats visible beats seen in 24 h.
    static func ring(state: PresenceState?, lastSeen: Date?, now: Date) -> Ring? {
        switch state {
        case .connected: return .connected
        case .visible: return .visible
        case nil:
            guard let lastSeen, now.timeIntervalSince(lastSeen) <= recentWindow else { return nil }
            return .recent
        }
    }
}
