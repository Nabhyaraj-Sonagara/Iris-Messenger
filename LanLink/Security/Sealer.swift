import Foundation
import CryptoKit

enum SealerError: Error, Equatable {
    case counterExhausted
    case authenticationFailed
}

/// AES-256-GCM with counter nonces (Technical Plan §3). The nonce is
/// 4 zero bytes + the 8-byte big-endian counter and is not sent; the
/// receiver expects exactly the next counter, so reordered, repeated or
/// skipped frames fail. Confined to one connection's queue.
final class Sealer {
    private let keys: HandshakeV2.SessionKeys
    private var sendCounter: UInt64
    private var recvCounter: UInt64

    init(keys: HandshakeV2.SessionKeys, sendCounter: UInt64 = 0, recvCounter: UInt64 = 0) {
        self.keys = keys
        self.sendCounter = sendCounter
        self.recvCounter = recvCounter
    }

    func seal(_ plaintext: Data) throws -> Data {
        guard sendCounter < UInt64.max else { throw SealerError.counterExhausted }
        let nonce = try Self.nonce(sendCounter)
        let box = try AES.GCM.seal(plaintext, using: keys.send, nonce: nonce)
        sendCounter += 1
        var out = Data(box.ciphertext)
        out.append(box.tag)
        return out
    }

    func open(_ ciphertext: Data) throws -> Data {
        guard recvCounter < UInt64.max else { throw SealerError.counterExhausted }
        guard ciphertext.count >= 16 else { throw SealerError.authenticationFailed }
        do {
            let nonce = try Self.nonce(recvCounter)
            let box = try AES.GCM.SealedBox(nonce: nonce,
                                            ciphertext: ciphertext.prefix(ciphertext.count - 16),
                                            tag: ciphertext.suffix(16))
            let plaintext = try AES.GCM.open(box, using: keys.recv)
            recvCounter += 1
            return plaintext
        } catch {
            throw SealerError.authenticationFailed
        }
    }

    static func nonce(_ counter: UInt64) throws -> AES.GCM.Nonce {
        var bytes = Data(repeating: 0, count: 4)
        withUnsafeBytes(of: counter.bigEndian) { bytes.append(contentsOf: $0) }
        return try AES.GCM.Nonce(data: bytes)
    }
}
