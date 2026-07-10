import Foundation
import SwiftData

/// A single chat message, persisted locally with SwiftData.
///
/// Note: message *content* is stored decrypted at rest on the local device
/// (the E2EE guarantee covers the wire, not the local database — same model
/// as iMessage/Signal desktop). Nothing here is ever synced to a cloud.
@Model
final class Message {
    /// Stable identity across both peers; the sender generates it and the
    /// receiver stores the same ID, which also deduplicates redelivery.
    @Attribute(.unique) var id: UUID

    /// Denormalized copy of the peer's MAC so chat views can run a cheap
    /// `#Predicate` filter without traversing the relationship.
    var peerMAC: String

    var text: String
    var isFromMe: Bool

    /// Whisper Mode: the receiver renders this message blurred until the
    /// mouse hovers directly over the bubble.
    var isWhisper: Bool

    var timestamp: Date
    var statusRaw: String
    var contact: Contact?

    enum DeliveryStatus: String {
        case sending   // queued, waiting for a live encrypted session
        case sent      // handed to the peer's TCP connection
        case failed    // no session could be established before the timeout
    }

    var status: DeliveryStatus {
        get { DeliveryStatus(rawValue: statusRaw) ?? .sent }
        set { statusRaw = newValue.rawValue }
    }

    init(id: UUID = UUID(),
         peerMAC: String,
         text: String,
         isFromMe: Bool,
         isWhisper: Bool = false,
         timestamp: Date = Date(),
         status: DeliveryStatus = .sent) {
        self.id = id
        self.peerMAC = peerMAC
        self.text = text
        self.isFromMe = isFromMe
        self.isWhisper = isWhisper
        self.timestamp = timestamp
        self.statusRaw = status.rawValue
    }
}
