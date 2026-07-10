import Foundation
import SwiftData

/// A known peer device, keyed by its hardware MAC address.
///
/// A `Contact` is created (and therefore permanently pinned to the sidebar)
/// the first time the user sends a message to a device, or when a device is
/// added manually via "Add Device by MAC".
@Model
final class Contact {
    /// The peer's hardware identifier, normalized to "AA:BB:CC:DD:EE:FF".
    /// This is the app's user ID — no phone numbers, no cloud accounts.
    @Attribute(.unique) var macAddress: String

    /// User-assigned nickname, e.g. "John's MacBook".
    var alias: String?

    /// The Bonjour-advertised host name, learned during the handshake.
    var deviceName: String?

    /// Last IP/host we reached this peer at. Used to reconnect when
    /// mDNS discovery is blocked (manual connection path).
    var lastKnownAddress: String?

    /// Trust-On-First-Use (TOFU) pin: the peer's Curve25519 public key as
    /// seen during the first successful handshake. If a later handshake
    /// presents a *different* key, the UI raises a trust warning — that is
    /// the signature of a man-in-the-middle or a re-imaged machine.
    var pinnedPublicKey: Data?

    var createdAt: Date
    var lastSeenAt: Date?

    @Relationship(deleteRule: .cascade, inverse: \Message.contact)
    var messages: [Message] = []

    init(macAddress: String,
         alias: String? = nil,
         deviceName: String? = nil,
         lastKnownAddress: String? = nil) {
        self.macAddress = macAddress
        self.alias = alias
        self.deviceName = deviceName
        self.lastKnownAddress = lastKnownAddress
        self.createdAt = Date()
    }

    /// What the sidebar shows: alias beats device name beats raw MAC.
    var displayName: String {
        if let alias, !alias.isEmpty { return alias }
        if let deviceName, !deviceName.isEmpty { return deviceName }
        return "Device \(macAddress)"
    }
}
