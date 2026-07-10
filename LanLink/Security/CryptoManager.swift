import Foundation
import CryptoKit

/// End-to-end encryption for LanLink.
///
/// ── THE E2EE DESIGN, IN FULL ─────────────────────────────────────────────
///
/// 1. IDENTITY KEY. Each device owns a long-term Curve25519 key-agreement
///    pair. The private key is generated on first launch and stored only in
///    the local Keychain. Only the 32-byte *public* key is ever transmitted.
///
/// 2. KEY EXCHANGE (ECDH). When two peers connect, they swap public keys in
///    the `hello` / `helloAck` handshake. Each side combines *its own
///    private key* with *the other side's public key*; the math of
///    Diffie-Hellman on Curve25519 guarantees both computations land on the
///    same shared secret, while a passive observer who saw both public keys
///    cannot reconstruct it.
///
/// 3. KEY DERIVATION (HKDF-SHA256). The raw ECDH secret is never used
///    directly. It is stretched through HKDF into a 256-bit AES key. Both
///    sides must feed HKDF byte-identical inputs, so the salt embeds the two
///    MAC identities *sorted* — initiator and responder therefore derive the
///    exact same session key without ever sending it.
///
/// 4. TRANSPORT ENCRYPTION (AES-256-GCM). Every payload — messages, nudges,
///    even heartbeat pings — is sealed with AES-GCM, which provides both
///    confidentiality and tamper detection (a 16-byte authentication tag).
///    `AES.GCM.seal` generates a fresh random 96-bit nonce per call; a nonce
///    is never reused under the same key. No plaintext content ever crosses
///    the wire.
///
/// 5. TRUST (TOFU). The peer's public key is pinned on first contact
///    (stored on the `Contact` record). A future handshake presenting a
///    different key raises a trust warning in the UI.
final class CryptoManager {

    enum CryptoError: Error {
        case invalidPeerKey
        case sealFailed
    }

    private static let keychainService = "com.lanlink.identity"
    private static let keychainAccount = "curve25519.private-key"

    /// Long-term identity private key. Loaded from the Keychain, or created
    /// and persisted on first launch.
    private let privateKey: Curve25519.KeyAgreement.PrivateKey

    /// The 32-byte public half, safe to broadcast (Bonjour TXT + handshake).
    let publicKeyData: Data

    init() {
        if let stored = KeychainStore.load(service: Self.keychainService,
                                           account: Self.keychainAccount),
           let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: stored) {
            privateKey = key
        } else {
            let key = Curve25519.KeyAgreement.PrivateKey()
            KeychainStore.save(key.rawRepresentation,
                               service: Self.keychainService,
                               account: Self.keychainAccount)
            privateKey = key
        }
        publicKeyData = privateKey.publicKey.rawRepresentation
    }

    /// Derives directional AES-256-GCM keys for one peer, mitigating replay/reflection.
    ///
    /// CRITICAL: We derive *two* keys from one ECDH secret — one for us→peer,
    /// one for peer→us. This prevents an attacker from replaying a message back
    /// to the sender: the same ciphertext fails authentication when decrypted
    /// with the opposite direction's key. Without directional binding, a reply
    /// attack defeats all authentication guarantees.
    ///
    /// - Parameters:
    ///   - peerPublicKey: the raw Curve25519 public key received in the handshake.
    ///   - localID / remoteID: the two MAC identities.
    ///   - isInitiator: true if we sent the hello; false if we sent helloAck.
    ///     The initiator uses the "send" key for outgoing; responder uses "recv".
    ///     Both sides always derive both keys — the split is in usage only.
    func sessionKeys(peerPublicKey: Data, localID: String, remoteID: String, isInitiator: Bool) throws -> (send: SymmetricKey, recv: SymmetricKey) {
        guard let peerKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKey) else {
            throw CryptoError.invalidPeerKey
        }

        let sharedSecret = try privateKey.sharedSecretFromKeyAgreement(with: peerKey)

        // HKDF-SHA256: both keys from one root, with different info strings.
        let sortedIDs = [localID, remoteID].sorted().joined(separator: "|")
        let salt = Data("LanLink-E2EE-v1|\(sortedIDs)".utf8)

        let keyA = sharedSecret.hkdfDerivedSymmetricKey(using: SHA256.self,
                                                        salt: salt,
                                                        sharedInfo: Data("aes-gcm-send".utf8),
                                                        outputByteCount: 32)
        let keyB = sharedSecret.hkdfDerivedSymmetricKey(using: SHA256.self,
                                                        salt: salt,
                                                        sharedInfo: Data("aes-gcm-recv".utf8),
                                                        outputByteCount: 32)

        // Initiator sends with A, receives with B. Responder is the opposite.
        return isInitiator ? (keyA, keyB) : (keyB, keyA)
    }

    /// AES-256-GCM encrypt. Returns the `combined` blob: nonce ‖ ciphertext ‖ tag.
    func seal(_ plaintext: Data, using key: SymmetricKey) throws -> Data {
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else {
            throw CryptoError.sealFailed
        }
        return combined
    }

    /// AES-256-GCM decrypt + authenticate. Throws if the ciphertext was
    /// tampered with or sealed under a different key.
    func open(_ combined: Data, using key: SymmetricKey) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: combined)
        return try AES.GCM.open(box, using: key)
    }
}
