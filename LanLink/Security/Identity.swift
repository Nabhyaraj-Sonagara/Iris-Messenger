import Foundation
import CryptoKit
import IOKit

enum IdentityError: Error, Equatable {
    /// The stored key bytes are not a Curve25519 private key.
    case corrupt
    /// A new key was generated but could not be saved.
    case unsaved
    /// The key store returned an error.
    case unreadable
}

/// This Mac's identity (Technical Plan §2).
///
/// * `peerID` names the long-term key: first 16 bytes of SHA-256 of the raw
///   public key, as 32 lowercase hex characters. "Your ID" is its first 8.
/// * `deviceID` names the Mac: first 16 bytes of
///   SHA-256("LanLink-device|" + IOPlatformUUID), as 32 hex characters.
struct Identity: @unchecked Sendable {
    // `Curve25519.KeyAgreement.PrivateKey` is an immutable value type.
    let privateKey: Curve25519.KeyAgreement.PrivateKey
    let publicKey: Data
    let peerID: String
    let deviceID: String
    let displayName: String

    init(privateKey: Curve25519.KeyAgreement.PrivateKey,
         deviceID: String,
         displayName: String) {
        self.privateKey = privateKey
        self.publicKey = privateKey.publicKey.rawRepresentation
        self.peerID = Identity.fingerprint(publicKey)
        self.deviceID = deviceID
        self.displayName = displayName
    }

    /// "Your ID": the first 8 characters of the peer ID.
    var shortID: String { String(peerID.prefix(8)) }

    static func load(from store: KeyStore,
                     deviceID: String = Identity.hardwareDeviceID(),
                     displayName: String = Host.current().localizedName ?? "Mac") throws -> Identity {
        switch store.load() {
        case .found(let data):
            guard let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data) else {
                throw IdentityError.corrupt
            }
            return Identity(privateKey: key, deviceID: deviceID, displayName: displayName)
        case .notFound:
            let key = Curve25519.KeyAgreement.PrivateKey()
            do {
                try store.save(key.rawRepresentation)
            } catch {
                throw IdentityError.unsaved
            }
            return Identity(privateKey: key, deviceID: deviceID, displayName: displayName)
        case .error:
            throw IdentityError.unreadable
        }
    }

    static func fingerprint(_ publicKey: Data) -> String {
        hex16(SHA256.hash(data: publicKey))
    }

    static let deviceIDDefaultsKey = "LanLink.deviceID"

    static func hardwareDeviceID(platformUUID: () -> String? = IOKitPlatformUUID.read,
                                 defaults: UserDefaults = .standard) -> String {
        let uuid: String
        if let hardware = platformUUID(), !hardware.isEmpty {
            uuid = hardware
        } else if let stored = defaults.string(forKey: deviceIDDefaultsKey) {
            uuid = stored
        } else {
            let fresh = UUID().uuidString
            defaults.set(fresh, forKey: deviceIDDefaultsKey)
            uuid = fresh
        }
        return hex16(SHA256.hash(data: Data(("LanLink-device|" + uuid).utf8)))
    }

    static func hex16(_ digest: SHA256.Digest) -> String {
        digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

/// Reads `kIOPlatformUUIDKey` from the `IOPlatformExpertDevice` entry.
enum IOKitPlatformUUID {
    static func read() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let property = IORegistryEntryCreateCFProperty(service,
                                                       kIOPlatformUUIDKey as CFString,
                                                       kCFAllocatorDefault, 0)
        return property?.takeRetainedValue() as? String
    }
}
