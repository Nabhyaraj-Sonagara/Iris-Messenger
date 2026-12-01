import Foundation
import SwiftData

/// Every fetch descriptor, built outside any actor. With strict concurrency
/// on Xcode 16, `#Predicate` key paths formed inside a `@MainActor` type
/// are flagged as non-`Sendable`; building them here avoids that.
enum Queries {

    // MARK: Contacts

    static func contact(_ deviceID: String) -> FetchDescriptor<Contact> {
        FetchDescriptor(predicate: #Predicate { $0.deviceID == deviceID })
    }

    static func requestContacts() -> FetchDescriptor<Contact> {
        FetchDescriptor(predicate: #Predicate { $0.isRequest == true },
                        sortBy: [SortDescriptor(\Contact.createdAt)])
    }

    // MARK: Conversations

    static func conversation(_ id: UUID) -> FetchDescriptor<Conversation> {
        FetchDescriptor(predicate: conversationPredicate(id))
    }

    static func conversationPredicate(_ id: UUID) -> Predicate<Conversation> {
        #Predicate { $0.id == id }
    }

    static func conversations(kind: ConversationKind) -> FetchDescriptor<Conversation> {
        let raw = kind.rawValue
        return FetchDescriptor(predicate: #Predicate { $0.kindRaw == raw })
    }

    // MARK: Messages

    static func messages(id: UUID) -> FetchDescriptor<Message> {
        FetchDescriptor(predicate: #Predicate { $0.id == id })
    }

    static func messages(in conversationID: UUID) -> FetchDescriptor<Message> {
        FetchDescriptor(predicate: messagePredicate(conversationID))
    }

    /// The newest message, for the sidebar preview.
    static func latestMessage(in conversationID: UUID) -> FetchDescriptor<Message> {
        var descriptor = FetchDescriptor(predicate: messagePredicate(conversationID),
                                         sortBy: [SortDescriptor(\Message.timestamp, order: .reverse)])
        descriptor.fetchLimit = 1
        return descriptor
    }

    static func messagePredicate(_ conversationID: UUID) -> Predicate<Message> {
        #Predicate { $0.conversationID == conversationID }
    }

    // MARK: Outbox

    static func outbox(id: UUID) -> FetchDescriptor<OutboxItem> {
        FetchDescriptor(predicate: #Predicate { $0.id == id })
    }

    static func outbox(messageID: UUID) -> FetchDescriptor<OutboxItem> {
        let optionalID: UUID? = messageID
        return FetchDescriptor(predicate: #Predicate { $0.messageID == optionalID })
    }

    static func outbox(messageID: UUID, recipient: String) -> FetchDescriptor<OutboxItem> {
        let optionalID: UUID? = messageID
        return FetchDescriptor(predicate: #Predicate { $0.messageID == optionalID && $0.recipientID == recipient })
    }

    static func outbox(recipient: String) -> FetchDescriptor<OutboxItem> {
        FetchDescriptor(predicate: #Predicate { $0.recipientID == recipient },
                        sortBy: [SortDescriptor(\OutboxItem.createdAt)])
    }

    static func outbox(recipient: String, conversationID: UUID) -> FetchDescriptor<OutboxItem> {
        let optionalID: UUID? = conversationID
        return FetchDescriptor(predicate: #Predicate { $0.recipientID == recipient && $0.conversationID == optionalID })
    }

    static func outbox(conversationID: UUID) -> FetchDescriptor<OutboxItem> {
        let optionalID: UUID? = conversationID
        return FetchDescriptor(predicate: #Predicate { $0.conversationID == optionalID })
    }

    static func outbox(state: OutboxState) -> FetchDescriptor<OutboxItem> {
        let raw = state.rawValue
        return FetchDescriptor(predicate: #Predicate { $0.stateRaw == raw })
    }

    static func outbox(state first: OutboxState, or second: OutboxState) -> FetchDescriptor<OutboxItem> {
        let a = first.rawValue
        let b = second.rawValue
        return FetchDescriptor(predicate: #Predicate { $0.stateRaw == a || $0.stateRaw == b })
    }

    static func outbox(createdBefore cutoff: Date) -> FetchDescriptor<OutboxItem> {
        FetchDescriptor(predicate: #Predicate { $0.createdAt < cutoff })
    }

    static func allOutbox() -> FetchDescriptor<OutboxItem> {
        FetchDescriptor(sortBy: [SortDescriptor(\OutboxItem.createdAt)])
    }
}
