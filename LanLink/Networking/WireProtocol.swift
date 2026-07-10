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
    /// Peer keyboard activity — drives the "typing…" indicator.
    case typing
    /// Announces an incoming file: name, size, chunk count.
    case fileStart
    /// One slice of a file transfer, delivered in order.
    case fileChunk
    /// A kind this build doesn't recognize (a newer peer). Ignored on
    /// receipt instead of tearing the session down, so future protocol
    /// additions stay backward-compatible from here on.
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PayloadKind(rawValue: raw) ?? .unknown
    }
}

struct SecurePayload: Codable {
    let kind: PayloadKind
    /// Message identity (deduplicates redelivery); random for other kinds.
    /// For file transfers this is the transfer ID shared by the `fileStart`
    /// header and every `fileChunk` that follows.
    let id: UUID
    /// Message body; nil for every other kind.
    let text: String?
    /// Whisper Mode flag — encrypted alongside the text so the network
    /// can't tell whispers apart from normal messages.
    let isWhisper: Bool
    /// Sender's clock at transmit time (seconds since 1970). For pings this
    /// is the value the peer echoes back so the sender can compute RTT.
    let sentAt: TimeInterval
    /// Pong only: the `sentAt` of the ping being answered.
    let echo: TimeInterval?

    // ── Attachment transfer (fileStart / fileChunk) ──
    /// fileStart: the original file name (display only — sanitized on receipt).
    let fileName: String?
    /// fileStart: total payload bytes, so the receiver can pre-validate.
    let fileSize: Int?
    /// fileStart: how many `fileChunk` packets follow.
    let totalChunks: Int?
    /// fileChunk: 0-based position of this slice.
    let chunkIndex: Int?
    /// fileChunk: the raw slice bytes (base64 inside the sealed JSON).
    let chunk: Data?

    /// typing: true while the peer's draft is non-empty.
    let isTyping: Bool?

    init(kind: PayloadKind,
         id: UUID,
         text: String?,
         isWhisper: Bool,
         sentAt: TimeInterval,
         echo: TimeInterval?,
         fileName: String? = nil,
         fileSize: Int? = nil,
         totalChunks: Int? = nil,
         chunkIndex: Int? = nil,
         chunk: Data? = nil,
         isTyping: Bool? = nil) {
        self.kind = kind
        self.id = id
        self.text = text
        self.isWhisper = isWhisper
        self.sentAt = sentAt
        self.echo = echo
        self.fileName = fileName
        self.fileSize = fileSize
        self.totalChunks = totalChunks
        self.chunkIndex = chunkIndex
        self.chunk = chunk
        self.isTyping = isTyping
    }
}

/// Attachment transfer parameters, shared by sender and receiver.
enum FileTransferConfig {
    /// Raw bytes per `fileChunk`. The chunk is base64-encoded twice on the
    /// wire (payload JSON, then the sealed blob inside the packet JSON),
    /// inflating it ~1.8× — 192 KiB stays comfortably under
    /// `FrameCodec.maxFrameLength`.
    static let chunkSize = 192 * 1024
    /// Hard per-file ceiling. Both ends hold the whole file in memory
    /// during a transfer, so this bounds the allocation a peer can force.
    static let maxFileBytes = 100 * 1024 * 1024
    /// An incoming transfer that receives no chunk for this long is
    /// abandoned (the sender died mid-stream; transfers don't resume).
    static let stallTimeout: TimeInterval = 30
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
