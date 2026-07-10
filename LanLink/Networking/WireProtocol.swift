import Foundation

/// LanLink's wire protocol.
///
/// Every frame on the TCP stream is:
///
///     [4-byte big-endian length][JSON-encoded WirePacket]
///
/// Only the two handshake packets (`hello` / `helloAck`) carry plaintext
/// fields — and those fields are, by definition, public: an identity string
/// and a Curve25519 *public* key. Every application payload (messages,
/// nudges, heartbeats) is a `sealed` packet whose body is an AES-GCM blob,
/// so a network observer cannot even distinguish a nudge from a message
/// from a ping.

enum PacketType: String, Codable {
    /// Handshake step 1, initiator → responder. Plaintext identity + public key.
    case hello
    /// Handshake step 2, responder → initiator. Plaintext identity + public key.
    case helloAck
    /// Everything else: AES-256-GCM ciphertext of a `SecurePayload`.
    case sealed
}

/// The outer envelope actually written to the socket.
struct WirePacket: Codable {
    let type: PacketType
    /// Sender's MAC identity (or hashed ID — treated as opaque).
    let senderMAC: String
    /// Human-readable device name; present on handshake packets only.
    let senderName: String?
    /// Raw Curve25519 public key; present on handshake packets only.
    let publicKey: Data?
    /// AES-GCM combined blob (nonce ‖ ciphertext ‖ tag); present on `sealed`.
    let ciphertext: Data?
}

/// What lives *inside* the encryption. The kind byte travels encrypted, so
/// traffic analysis can't classify packets.
enum PayloadKind: String, Codable {
    case message
    case nudge
    case ping
    case pong
}

struct SecurePayload: Codable {
    let kind: PayloadKind
    /// Message identity (deduplicates redelivery); random for other kinds.
    let id: UUID
    /// Message body; nil for nudge/ping/pong.
    let text: String?
    /// Whisper Mode flag — encrypted alongside the text so the network
    /// can't tell whispers apart from normal messages.
    let isWhisper: Bool
    /// Sender's clock at transmit time (seconds since 1970). For pings this
    /// is the value the peer echoes back so the sender can compute RTT.
    let sentAt: TimeInterval
    /// Pong only: the `sentAt` of the ping being answered.
    let echo: TimeInterval?
}

/// Shared JSON coders (JSONEncoder/Decoder are safe to share once configured).
enum WireCoding {
    static let encoder = JSONEncoder()
    static let decoder = JSONDecoder()
}

/// Length-prefixed framing over the TCP byte stream.
enum FrameCodec {
    /// Hard ceiling per frame; anything larger is treated as a protocol
    /// violation and the connection is dropped.
    static let maxFrameLength = 1 << 20 // 1 MiB

    enum FrameError: Error { case oversized }

    static func frame(_ packet: WirePacket) throws -> Data {
        let body = try WireCoding.encoder.encode(packet)
        // Enforce the ceiling on the *send* side too — otherwise an
        // oversized message would be written successfully here and then
        // tear down the session when the peer's receive loop rejects it.
        guard body.count <= maxFrameLength else { throw FrameError.oversized }
        let length = UInt32(body.count)
        var out = Data(capacity: body.count + 4)
        out.append(UInt8((length >> 24) & 0xFF))
        out.append(UInt8((length >> 16) & 0xFF))
        out.append(UInt8((length >> 8) & 0xFF))
        out.append(UInt8(length & 0xFF))
        out.append(body)
        return out
    }

    /// Parses the 4-byte big-endian length header. Byte-wise math avoids
    /// any alignment assumptions on the incoming Data slice.
    static func length(from header: Data) -> Int {
        let bytes = [UInt8](header)
        guard bytes.count == 4 else { return -1 }
        return (Int(bytes[0]) << 24) | (Int(bytes[1]) << 16) | (Int(bytes[2]) << 8) | Int(bytes[3])
    }
}
