import Foundation
import SwiftData
import UniformTypeIdentifiers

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

    // ── Attachment (nil on plain text messages) ──

    /// Original file name, shown in the bubble ("IMG_0412.jpeg").
    var attachmentName: String?
    /// File name inside the local attachments directory. Stored relative —
    /// the sandbox container path can change between launches. `nil` while
    /// an incoming transfer is still assembling (or after it failed).
    var attachmentFile: String?
    /// Payload size in bytes.
    var attachmentSize: Int?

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

extension Message {
    var isAttachment: Bool { attachmentName != nil }

    /// Resolved on demand against the current container location.
    var attachmentURL: URL? { attachmentFile.map(AttachmentStore.url(for:)) }

    /// Whether the attachment should render as an inline thumbnail.
    var isImageAttachment: Bool {
        guard let name = attachmentName else { return false }
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .image)
    }
}
