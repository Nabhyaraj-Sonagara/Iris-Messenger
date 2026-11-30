import Foundation
import SwiftData
import CryptoKit

enum ConversationKind: String, Sendable {
    case direct, group
}

@Model
final class Conversation {
    /// For direct chats, `directID(a, b)`.
    @Attribute(.unique) var id: UUID
    var kindRaw: String
    var title: String?
    var adminID: String?
    var epoch: Int = 0
    var lamport: Int = 0
    var memberIDs: [String] = []
    var removedSelf: Bool = false
    var createdAt: Date
    var lastActivityAt: Date

    init(id: UUID, kind: ConversationKind, title: String? = nil, adminID: String? = nil,
         epoch: Int = 0, memberIDs: [String], now: Date = Date()) {
        self.id = id
        self.kindRaw = kind.rawValue
        self.title = title
        self.adminID = adminID
        self.epoch = epoch
        self.memberIDs = memberIDs
        self.createdAt = now
        self.lastActivityAt = now
    }

    var kind: ConversationKind {
        get { ConversationKind(rawValue: kindRaw) ?? .direct }
        set { kindRaw = newValue.rawValue }
    }

    var isGroup: Bool { kind == .group }

    /// The two device IDs sorted, joined with "|", SHA-256; the first 16
    /// bytes form a version-4 / RFC 4122 UUID. Both Macs compute the same ID.
    static func directID(_ a: String, _ b: String) -> UUID {
        let sorted = [a, b].sorted()
        let digest = SHA256.hash(data: Data("\(sorted[0])|\(sorted[1])".utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
