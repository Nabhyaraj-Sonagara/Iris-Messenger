import Foundation
import SwiftData

enum OutboxKind: String, Sendable {
    case message, file, roster, leave
}

enum OutboxState: String, Sendable, CaseIterable {
    case waiting, needsUpdate, blocked, sent, acked, expired, cancelled

    var isOpen: Bool { self == .waiting || self == .needsUpdate || self == .blocked || self == .sent }
}

/// One payload to one recipient, kept until acked, expired (7 days) or
/// cancelled (Technical Plan §6).
@Model
final class OutboxItem {
    @Attribute(.unique) var id: UUID
    /// The acked ID: the `Message.id`, or the payload ID for rosters/leaves.
    var messageID: UUID?
    var conversationID: UUID?
    var recipientID: String
    var kindRaw: String
    /// Encoded `SecurePayload`; for files, the `fileStart` template.
    var payload: Data
    var stateRaw: String
    var attempts: Int = 0
    var createdAt: Date

    init(id: UUID = UUID(), messageID: UUID?, conversationID: UUID?, recipientID: String,
         kind: OutboxKind, payload: Data, now: Date = Date()) {
        self.id = id
        self.messageID = messageID
        self.conversationID = conversationID
        self.recipientID = recipientID
        self.kindRaw = kind.rawValue
        self.payload = payload
        self.stateRaw = OutboxState.waiting.rawValue
        self.createdAt = now
    }

    var kind: OutboxKind {
        get { OutboxKind(rawValue: kindRaw) ?? .message }
        set { kindRaw = newValue.rawValue }
    }

    var state: OutboxState {
        get { OutboxState(rawValue: stateRaw) ?? .waiting }
        set { stateRaw = newValue.rawValue }
    }

    var decodedPayload: SecurePayload? {
        try? WireCoding.decoder().decode(SecurePayload.self, from: payload)
    }
}
