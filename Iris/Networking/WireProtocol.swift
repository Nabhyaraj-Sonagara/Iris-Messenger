import Foundation

/// Iris's wire protocol, version 2 (Technical Plan §4).
///
/// Every frame on the TCP stream is `[4-byte big-endian length][JSON WirePacket]`.
/// Only `hello` / `helloAck` carry plaintext fields (peer ID, capabilities,
/// public keys). Everything else, including the device ID and name, is a
/// `sealed` packet whose body is AES-GCM ciphertext of a `SecurePayload`.

enum PacketType: String, Codable, Sendable {
    case hello
    case helloAck
    case sealed
    /// A type from a newer build; the packet is skipped.
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PacketType(rawValue: raw) ?? .unknown
    }
}

/// The outer envelope written to the socket.
struct WirePacket: Codable, Sendable {
    let type: PacketType
    let peerID: String
    var proto: Int?
    var caps: [String]?
    var staticKey: Data?
    var ephemeralKey: Data?
    var ciphertext: Data?

    init(type: PacketType, peerID: String, proto: Int? = nil, caps: [String]? = nil,
         staticKey: Data? = nil, ephemeralKey: Data? = nil, ciphertext: Data? = nil) {
        self.type = type
        self.peerID = peerID
        self.proto = proto
        self.caps = caps
        self.staticKey = staticKey
        self.ephemeralKey = ephemeralKey
        self.ciphertext = ciphertext
    }

    var helloFields: HandshakeV2.HelloFields? {
        guard let proto, let staticKey, let ephemeralKey else { return nil }
        return HandshakeV2.HelloFields(proto: proto, caps: caps ?? [], peerID: peerID,
                                       staticKey: staticKey, ephemeralKey: ephemeralKey)
    }
}

/// What lives inside the encryption.
enum PayloadKind: String, Codable, Sendable {
    case message
    case nudge
    case ping
    case pong
    case typing
    case fileStart
    case fileChunk
    case ready
    case ack
    case fileReply
    case roster
    case epochSync
    case leave
    case roomEnd
    case verifyCommit
    case verifyNonce
    case verifyReveal
    // The place Room (v3): an open board for everyone at an event.
    case placeKnock
    case placeAdmit
    case placeDeny
    case placeRoster
    case placePost
    case placeLeave
    case placeHandoff
    /// Edits a message you sent: `editOf` names it, `text` is the new text.
    case edit
    /// Edits a post you made on the Room's board (`place.post`, same ID).
    case placeEdit
    /// A kind from a newer build; skipped on receipt.
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PayloadKind(rawValue: raw) ?? .unknown
    }

    var isVerify: Bool {
        self == .verifyCommit || self == .verifyNonce || self == .verifyReveal
    }

    var isPlace: Bool {
        switch self {
        case .placeKnock, .placeAdmit, .placeDeny, .placeRoster, .placePost, .placeLeave, .placeHandoff,
             .placeEdit:
            return true
        default:
            return false
        }
    }
}

enum FileDecisionWire: String, Codable, Sendable {
    case accept, refuse, alreadyHave
}

struct EpochEntry: Codable, Sendable, Equatable {
    let conversationID: UUID
    let epoch: Int
}

struct RosterMember: Codable, Sendable, Equatable {
    let deviceID: String
    let publicKey: Data
    let name: String
}

struct RosterPayload: Codable, Sendable, Equatable {
    let epoch: Int
    let title: String
    let adminID: String
    let isRoom: Bool
    let durationSeconds: Int?
    let members: [RosterMember]
}

struct SecurePayload: Codable, Sendable {
    let kind: PayloadKind
    /// Message ID (dedupe), transfer ID (files), acknowledged ID (`ack`),
    /// or random for other kinds.
    let id: UUID
    var text: String?
    var isWhisper: Bool
    var sentAt: TimeInterval
    var echo: TimeInterval?

    // Files
    var fileName: String?
    var fileSize: Int?
    var totalChunks: Int?
    var chunkIndex: Int?
    var chunk: Data?
    var fileDecision: FileDecisionWire?

    var isTyping: Bool?

    // v2
    /// Absent means the direct chat with the sender.
    var conversationID: UUID?
    var lamport: Int?
    var epoch: Int?
    var transcript: Data?
    var deviceID: String?
    var name: String?
    var roster: RosterPayload?
    var epochs: [EpochEntry]?
    var commit: Data?
    var nonce: Data?
    /// v3: the place Room.
    var place: PlacePayload?
    /// v3 live typing (direct chats, `typing` payloads): the sender has
    /// Live on, and their draft as it stands.
    var liveOn: Bool?
    var liveDraft: String?
    /// `edit`: the message being edited.
    var editOf: UUID?

    init(kind: PayloadKind,
         id: UUID = UUID(),
         text: String? = nil,
         isWhisper: Bool = false,
         sentAt: TimeInterval = Date().timeIntervalSince1970,
         echo: TimeInterval? = nil,
         fileName: String? = nil,
         fileSize: Int? = nil,
         totalChunks: Int? = nil,
         chunkIndex: Int? = nil,
         chunk: Data? = nil,
         fileDecision: FileDecisionWire? = nil,
         isTyping: Bool? = nil,
         conversationID: UUID? = nil,
         lamport: Int? = nil,
         epoch: Int? = nil,
         transcript: Data? = nil,
         deviceID: String? = nil,
         name: String? = nil,
         roster: RosterPayload? = nil,
         epochs: [EpochEntry]? = nil,
         commit: Data? = nil,
         nonce: Data? = nil,
         place: PlacePayload? = nil,
         liveOn: Bool? = nil,
         liveDraft: String? = nil,
         editOf: UUID? = nil) {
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
        self.fileDecision = fileDecision
        self.isTyping = isTyping
        self.conversationID = conversationID
        self.lamport = lamport
        self.epoch = epoch
        self.transcript = transcript
        self.deviceID = deviceID
        self.name = name
        self.roster = roster
        self.epochs = epochs
        self.commit = commit
        self.nonce = nonce
        self.place = place
        self.liveOn = liveOn
        self.liveDraft = liveDraft
        self.editOf = editOf
    }

    private enum CodingKeys: String, CodingKey {
        case kind, id, text, isWhisper, sentAt, echo
        case fileName, fileSize, totalChunks, chunkIndex, chunk, fileDecision
        case isTyping, conversationID, lamport, epoch, transcript, deviceID, name
        case roster, epochs, commit, nonce, place, liveOn, liveDraft, editOf
    }

    /// `kind` and `id` are required; every other field is optional so older
    /// v2 builds can decode newer payloads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(PayloadKind.self, forKey: .kind)
        id = try c.decode(UUID.self, forKey: .id)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        isWhisper = try c.decodeIfPresent(Bool.self, forKey: .isWhisper) ?? false
        sentAt = try c.decodeIfPresent(TimeInterval.self, forKey: .sentAt) ?? 0
        echo = try c.decodeIfPresent(TimeInterval.self, forKey: .echo)
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName)
        fileSize = try c.decodeIfPresent(Int.self, forKey: .fileSize)
        totalChunks = try c.decodeIfPresent(Int.self, forKey: .totalChunks)
        chunkIndex = try c.decodeIfPresent(Int.self, forKey: .chunkIndex)
        chunk = try c.decodeIfPresent(Data.self, forKey: .chunk)
        fileDecision = try c.decodeIfPresent(FileDecisionWire.self, forKey: .fileDecision)
        isTyping = try c.decodeIfPresent(Bool.self, forKey: .isTyping)
        conversationID = try c.decodeIfPresent(UUID.self, forKey: .conversationID)
        lamport = try c.decodeIfPresent(Int.self, forKey: .lamport)
        epoch = try c.decodeIfPresent(Int.self, forKey: .epoch)
        transcript = try c.decodeIfPresent(Data.self, forKey: .transcript)
        deviceID = try c.decodeIfPresent(String.self, forKey: .deviceID)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        roster = try c.decodeIfPresent(RosterPayload.self, forKey: .roster)
        epochs = try c.decodeIfPresent([EpochEntry].self, forKey: .epochs)
        commit = try c.decodeIfPresent(Data.self, forKey: .commit)
        nonce = try c.decodeIfPresent(Data.self, forKey: .nonce)
        place = try c.decodeIfPresent(PlacePayload.self, forKey: .place)
        liveOn = try c.decodeIfPresent(Bool.self, forKey: .liveOn)
        liveDraft = try c.decodeIfPresent(String.self, forKey: .liveDraft)
        editOf = try c.decodeIfPresent(UUID.self, forKey: .editOf)
    }
}

/// Capabilities advertised in `hello` / `helloAck`.
enum Capability: String, CaseIterable, Sendable {
    case ack, groups, rooms, verify, place, live, edit

    static let advertised: [Capability] = Capability.allCases
    static var advertisedRaw: [String] { advertised.map(\.rawValue) }

    /// The capability a payload needs (Technical Plan §4), decided from the
    /// whole payload. `nil` means none.
    static func required(for payload: SecurePayload, isRoomConversation: Bool) -> Capability? {
        switch payload.kind {
        case .roster:
            return payload.roster?.isRoom == true ? .rooms : .groups
        case .roomEnd:
            return .rooms
        case .epochSync, .leave:
            return .groups
        case .message, .nudge, .typing, .fileStart, .fileChunk:
            guard payload.conversationID != nil else { return nil }
            return isRoomConversation ? .rooms : .groups
        case .ack:
            return .ack
        case .verifyCommit, .verifyNonce, .verifyReveal:
            return .verify
        case .placeKnock, .placeAdmit, .placeDeny, .placeRoster, .placePost, .placeLeave, .placeHandoff,
             .placeEdit:
            return .place
        case .edit:
            return .edit
        case .ping, .pong, .ready, .fileReply, .unknown:
            return nil
        }
    }
}

enum WireProtocol {
    static let protocolVersion = 2
}

/// Attachment transfer parameters, shared by sender and receiver.
enum FileTransferConfig {
    /// Raw bytes per `fileChunk`; base64 twice on the wire (~1.8×), well
    /// under `FrameCodec.maxFrameLength`.
    static let chunkSize = 192 * 1024
    /// One-to-one file limit.
    static let maxFileBytes = 100 * 1024 * 1024
    /// Group file limit.
    static let groupMaxFileBytes = 25 * 1024 * 1024
    /// An incoming transfer with no chunk for this long is abandoned.
    static let stallTimeout: TimeInterval = 30
    /// How long a sender waits for `fileReply`.
    static let replyTimeout: TimeInterval = 10
    /// How long a sender waits for the receiver's ack after the last chunk.
    static let ackTimeout: TimeInterval = 30
}

enum WireCoding {
    static func encoder() -> JSONEncoder { JSONEncoder() }
    static func decoder() -> JSONDecoder { JSONDecoder() }
}

/// Length-prefixed framing over the TCP byte stream.
enum FrameCodec {
    static let maxFrameLength = 1 << 20 // 1 MiB

    enum FrameError: Error { case oversized }

    /// Encodes a packet body. Throws `.oversized` past the frame ceiling, so
    /// the caller reports the send as failed instead of the peer tearing
    /// the session down.
    static func encodeBody(_ packet: WirePacket) throws -> Data {
        let body = try WireCoding.encoder().encode(packet)
        guard body.count <= maxFrameLength else { throw FrameError.oversized }
        return body
    }

    static func frame(body: Data) -> Data {
        let length = UInt32(body.count)
        var out = Data(capacity: body.count + 4)
        out.append(UInt8((length >> 24) & 0xFF))
        out.append(UInt8((length >> 16) & 0xFF))
        out.append(UInt8((length >> 8) & 0xFF))
        out.append(UInt8(length & 0xFF))
        out.append(body)
        return out
    }

    static func length(from header: Data) -> Int {
        let bytes = [UInt8](header)
        guard bytes.count == 4 else { return -1 }
        return (Int(bytes[0]) << 24) | (Int(bytes[1]) << 16) | (Int(bytes[2]) << 8) | Int(bytes[3])
    }
}
