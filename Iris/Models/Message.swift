import Foundation
import SwiftData
import UniformTypeIdentifiers

enum MessageStatus: String, Sendable, CaseIterable {
    case queued, sent, delivered, failed
    /// Incoming file still arriving.
    case receiving
    /// A file the receiver refused.
    case refused
}

/// One chat message. Content is stored decrypted on this Mac only.
/// `id` is not unique: duplicates are checked in code (Technical Plan §6).
@Model
final class Message {
    var id: UUID
    var conversationID: UUID
    /// Always a device ID, including this Mac's own.
    var senderID: String
    var lamport: Int = 0
    var text: String
    var isWhisper: Bool = false
    var timestamp: Date
    var statusRaw: String
    var systemEvent: String?
    var arrivedLate: Bool = false
    var attachmentName: String?
    var attachmentFile: String?
    var attachmentSize: Int?

    init(id: UUID = UUID(), conversationID: UUID, senderID: String, lamport: Int,
         text: String, isWhisper: Bool = false, timestamp: Date = Date(),
         status: MessageStatus) {
        self.id = id
        self.conversationID = conversationID
        self.senderID = senderID
        self.lamport = lamport
        self.text = text
        self.isWhisper = isWhisper
        self.timestamp = timestamp
        self.statusRaw = status.rawValue
    }

    var status: MessageStatus {
        get { MessageStatus(rawValue: statusRaw) ?? .sent }
        set { statusRaw = newValue.rawValue }
    }

    var isSystem: Bool { systemEvent != nil }
    var isAttachment: Bool { attachmentName != nil }

    var isImageAttachment: Bool {
        guard let name = attachmentName else { return false }
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .image)
    }
}
