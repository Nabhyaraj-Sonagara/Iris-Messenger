import Foundation
import CryptoKit

/// Handshake v2 (Technical Plan §3): ee + se + es key agreements, bound to
/// the exact bytes of both handshake packets by the transcript hash.
enum HandshakeV2 {

    struct HelloFields: Codable, Sendable, Equatable {
        let proto: Int
        let caps: [String]
        let peerID: String
        let staticKey: Data
        let ephemeralKey: Data
    }

    struct ReadyFields: Codable, Sendable, Equatable {
        let transcript: Data
        let deviceID: String
        let name: String
    }

    // `SymmetricKey` is an immutable value type; CryptoKit does not mark it Sendable.
    struct SessionKeys: @unchecked Sendable {
        let send: SymmetricKey
        let recv: SymmetricKey
    }

    enum HandshakeError: Error { case invalidKey }

    static let info = Data("LanLink-v2 session".utf8)

    /// `peerID` must be the fingerprint of `staticKey`, and both keys must
    /// parse as Curve25519 public keys.
    static func validate(_ hello: HelloFields) -> Bool {
        guard (try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: hello.staticKey)) != nil,
              (try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: hello.ephemeralKey)) != nil
        else { return false }
        return hello.peerID == Identity.fingerprint(hello.staticKey)
    }

    /// SHA-256(hello bytes ‖ helloAck bytes), initiator's packet first.
    static func transcript(helloBytes: Data, helloAckBytes: Data) -> Data {
        var input = helloBytes
        input.append(helloAckBytes)
        return Data(SHA256.hash(data: input))
    }

    static func deriveKeys(local: Identity,
                           localEphemeral: Curve25519.KeyAgreement.PrivateKey,
                           remote: HelloFields,
                           isInitiator: Bool,
                           transcript: Data) throws -> SessionKeys {
        guard let remoteStatic = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: remote.staticKey),
              let remoteEphemeral = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: remote.ephemeralKey)
        else { throw HandshakeError.invalidKey }

        // dh1 = DH(e_I, e_R); dh2 = DH(s_I, e_R); dh3 = DH(e_I, s_R).
        let dh1 = try localEphemeral.sharedSecretFromKeyAgreement(with: remoteEphemeral)
        let dh2: SharedSecret
        let dh3: SharedSecret
        if isInitiator {
            dh2 = try local.privateKey.sharedSecretFromKeyAgreement(with: remoteEphemeral)
            dh3 = try localEphemeral.sharedSecretFromKeyAgreement(with: remoteStatic)
        } else {
            dh2 = try localEphemeral.sharedSecretFromKeyAgreement(with: remoteStatic)
            dh3 = try local.privateKey.sharedSecretFromKeyAgreement(with: remoteEphemeral)
        }

        var ikm = Data()
        for secret in [dh1, dh2, dh3] {
            secret.withUnsafeBytes { ikm.append(contentsOf: $0) }
        }
        let okm = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: ikm),
                                         salt: transcript,
                                         info: info,
                                         outputByteCount: 64)
        let bytes = okm.withUnsafeBytes { Data($0) }
        let initiatorToResponder = SymmetricKey(data: bytes.prefix(32))
        let responderToInitiator = SymmetricKey(data: bytes.suffix(32))
        return isInitiator
            ? SessionKeys(send: initiatorToResponder, recv: responderToInitiator)
            : SessionKeys(send: responderToInitiator, recv: initiatorToResponder)
    }
}
