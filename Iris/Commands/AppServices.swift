import Foundation

/// What commands may do to chats (design item 43). Protocols only, so the
/// Commands folder compiles in the hostless test target.
@MainActor
protocol ChatActions: AnyObject {
    func sendNudge(in conversationID: UUID, all: Bool)
    func sendWhisper(_ text: String, in conversationID: UUID)
    func createGroup(title: String, members: [String]) throws -> Conversation
    func addMember(_ deviceID: String, to conversationID: UUID)
    func removeMember(_ deviceID: String, from conversationID: UUID)
    func leave(_ conversationID: UUID)
    func endRoom(_ conversationID: UUID)
}

@MainActor
protocol TrustActions: AnyObject {
    func acceptPendingKey(deviceID: String)
    func keepOldKey(deviceID: String)
    func acceptRequest(deviceID: String)
    func declineRequest(deviceID: String)
}

@MainActor
protocol UpdateChecking: AnyObject {
    func checkForUpdates()
}

@MainActor
struct AppServices {
    let chat: ChatActions
    let trust: TrustActions
    let updates: UpdateChecking
    let contacts: () -> [Contact]
}

/// `ChatActions` and `TrustActions` over the real services.
@MainActor
final class LiveActions: ChatActions, TrustActions {
    let conversations: ConversationService
    let router: MessageRouter

    init(conversations: ConversationService, router: MessageRouter) {
        self.conversations = conversations
        self.router = router
    }

    func sendNudge(in conversationID: UUID, all: Bool) {
        let conversations = self.conversations
        Task { await conversations.sendNudge(in: conversationID) }
    }

    func sendWhisper(_ text: String, in conversationID: UUID) {
        conversations.send(text: text, whisper: true, in: conversationID)
    }

    func createGroup(title: String, members: [String]) throws -> Conversation {
        try conversations.createGroup(title: title, members: members)
    }

    func addMember(_ deviceID: String, to conversationID: UUID) {
        guard let group = conversations.conversation(conversationID) else { return }
        try? conversations.addMember(deviceID, to: group)
    }

    func removeMember(_ deviceID: String, from conversationID: UUID) {
        guard let group = conversations.conversation(conversationID) else { return }
        try? conversations.removeMember(deviceID, from: group)
    }

    func leave(_ conversationID: UUID) {
        guard let group = conversations.conversation(conversationID) else { return }
        try? conversations.leave(group)
    }

    func endRoom(_ conversationID: UUID) {
        let conversations = self.conversations
        Task { await conversations.endRoom(conversationID) }
    }

    func acceptPendingKey(deviceID: String) {
        router.acceptPendingKey(deviceID: deviceID)
    }

    func keepOldKey(deviceID: String) {
        let router = self.router
        Task { await router.keepOldKey(deviceID: deviceID) }
    }

    func acceptRequest(deviceID: String) {
        router.acceptRequest(deviceID: deviceID)
    }

    func declineRequest(deviceID: String) {
        guard let contact = conversations.contact(deviceID), contact.isRequest else { return }
        conversations.decline(contact)
    }
}
