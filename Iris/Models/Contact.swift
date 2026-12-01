import Foundation
import SwiftData

enum ContactTrust: String, Sendable {
    case unverified, verified
}

/// A known Mac, keyed by its device ID (Technical Plan §2, §5).
/// `publicKey` / `peerID` are the pin; for a request, the provisional key.
@Model
final class Contact {
    @Attribute(.unique) var deviceID: String
    var peerID: String
    var publicKey: Data
    var pendingPublicKey: Data?
    var pendingSince: Date?
    /// At most the 10 most recent keys the user chose not to trust.
    var rejectedKeys: [Data] = []
    var alias: String?
    var deviceName: String?
    var lastKnownAddress: String?
    var trustRaw: String = ContactTrust.unverified.rawValue
    var isRequest: Bool = false
    /// The admin whose group roster introduced this contact.
    var introducedBy: String?
    var caps: [String] = []
    var createdAt: Date
    var lastSeenAt: Date?

    static let maxRejectedKeys = 10

    init(deviceID: String, publicKey: Data, deviceName: String? = nil,
         isRequest: Bool = false, introducedBy: String? = nil, now: Date = Date()) {
        self.deviceID = deviceID
        self.publicKey = publicKey
        self.peerID = Identity.fingerprint(publicKey)
        self.deviceName = deviceName
        self.isRequest = isRequest
        self.introducedBy = introducedBy
        self.createdAt = now
    }

    var trust: ContactTrust {
        get { ContactTrust(rawValue: trustRaw) ?? .unverified }
        set { trustRaw = newValue.rawValue }
    }

    /// Alias beats device name; never shows the device ID.
    var displayName: String {
        if let alias, !alias.isEmpty { return alias }
        if let deviceName, !deviceName.isEmpty { return deviceName }
        return "Unnamed Mac"
    }

    /// Replaces the pin (and its peer ID).
    func pin(_ key: Data) {
        publicKey = key
        peerID = Identity.fingerprint(key)
    }

    func reject(_ key: Data) {
        rejectedKeys.removeAll { $0 == key }
        rejectedKeys.append(key)
        if rejectedKeys.count > Self.maxRejectedKeys {
            rejectedKeys.removeFirst(rejectedKeys.count - Self.maxRejectedKeys)
        }
    }
}
