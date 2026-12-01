import Foundation

/// Message order for every conversation (Technical Plan §7):
/// `(lamport, senderID, id.uuidString)`, so every Mac breaks ties the same way.
enum Ordering {
    static func sorted(_ messages: [Message]) -> [Message] {
        messages.sorted(by: precedes)
    }

    static func precedes(_ a: Message, _ b: Message) -> Bool {
        key(lamport: a.lamport, senderID: a.senderID, id: a.id)
            < key(lamport: b.lamport, senderID: b.senderID, id: b.id)
    }

    static func key(lamport: Int, senderID: String, id: UUID) -> OrderKey {
        OrderKey(lamport: lamport, senderID: senderID, id: id.uuidString)
    }

    struct OrderKey: Comparable {
        let lamport: Int
        let senderID: String
        let id: String

        static func < (a: OrderKey, b: OrderKey) -> Bool {
            if a.lamport != b.lamport { return a.lamport < b.lamport }
            if a.senderID != b.senderID { return a.senderID < b.senderID }
            return a.id < b.id
        }
    }
}
