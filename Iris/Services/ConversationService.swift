import Foundation
import SwiftData

enum GroupError: Error, Equatable {
    case notAContact(String)
    case tooManyMembers
    case notAdmin
    case adminCannotLeave
}

/// Saves and shows conversations: direct chats, Requests and groups.
/// Receiving policy (pins, dedupe, acks) lives in `MessageRouter`; this
/// service writes the rows.
@MainActor
final class ConversationService {

    static let maxRequests = 20
    static let maxMessagesPerRequest = 50
    static let maxRequestTextBytes = 4096
    static let maxGroupOthers = 7

    let context: ModelContext
    let identity: Identity
    let router: MessageRouter
    let attachments: AttachmentStore
    weak var ui: UIEventSink?
    weak var rooms: RoomStore?
    /// Which messages were edited.
    let edits: MessageEdits
    var clock: () -> Date = Date.init

    private var lastTypingSentAt: [UUID: Date] = [:]

    init(context: ModelContext, identity: Identity, router: MessageRouter,
         attachments: AttachmentStore, ui: UIEventSink?, edits: MessageEdits? = nil) {
        self.edits = edits ?? MessageEdits(file: nil)
        self.context = context
        self.identity = identity
        self.router = router
        self.attachments = attachments
        self.ui = ui
    }

    private var me: String { identity.deviceID }

    // MARK: - Lookups

    func conversation(_ id: UUID) -> Conversation? {
        (try? context.fetch(Queries.conversation(id)))?.first
    }

    func contact(_ deviceID: String) -> Contact? {
        (try? context.fetch(Queries.contact(deviceID)))?.first
    }

    func message(_ id: UUID) -> Message? {
        (try? context.fetch(Queries.messages(id: id)))?.first
    }

    func messages(in conversationID: UUID) -> [Message] {
        Ordering.sorted((try? context.fetch(Queries.messages(in: conversationID))) ?? [])
    }

    func latestMessage(in conversationID: UUID) -> Message? {
        (try? context.fetch(Queries.latestMessage(in: conversationID)))?.first
    }

    func isGroup(_ id: UUID) -> Bool { conversation(id)?.isGroup == true }

    func isMember(_ deviceID: String, of conversationID: UUID) -> Bool {
        guard let conversation = conversation(conversationID), !conversation.removedSelf else { return false }
        return conversation.memberIDs.contains(deviceID)
    }

    /// Groups (not removed) whose roster on this Mac includes `deviceID`.
    func groups(sharedWith deviceID: String) -> [Conversation] {
        let all = (try? context.fetch(Queries.conversations(kind: .group))) ?? []
        return all.filter { !$0.removedSelf && $0.memberIDs.contains(deviceID) }
    }

    /// Groups to list in `epochSync` with `deviceID`: every group whose
    /// roster on this Mac includes it, including ones this Mac was removed
    /// from, so a stale sender learns of the newer epoch.
    func groupsForEpochSync(with deviceID: String) -> [Conversation] {
        let all = (try? context.fetch(Queries.conversations(kind: .group))) ?? []
        return all.filter { $0.memberIDs.contains(deviceID) }
    }

    func displayName(for deviceID: String) -> String {
        if deviceID == me { return "You" }
        return contact(deviceID)?.displayName ?? "Unnamed Mac"
    }

    func title(of conversation: Conversation) -> String {
        if conversation.isGroup { return conversation.title ?? "Group" }
        let other = conversation.memberIDs.first { $0 != me } ?? ""
        return displayName(for: other)
    }

    /// The other member of a direct chat.
    func peerDeviceID(of conversation: Conversation) -> String? {
        guard !conversation.isGroup else { return nil }
        return conversation.memberIDs.first { $0 != me }
    }

    @discardableResult
    func ensureDirectConversation(with deviceID: String) -> Conversation {
        let id = Conversation.directID(me, deviceID)
        if let existing = conversation(id) { return existing }
        let created = Conversation(id: id, kind: .direct, memberIDs: [me, deviceID], now: clock())
        context.insert(created)
        save()
        return created
    }

    func addSystemLine(_ text: String, in conversationID: UUID) {
        guard let conversation = conversation(conversationID) else { return }
        conversation.lamport += 1
        let line = Message(conversationID: conversationID, senderID: me, lamport: conversation.lamport,
                           text: text, timestamp: clock(), status: .delivered)
        line.systemEvent = text
        context.insert(line)
        conversation.lastActivityAt = clock()
        save()
    }

    // MARK: - Receiving messages

    /// Saves an incoming `message`; returns whether it was saved (the
    /// router acks only then). Creates Requests for strangers.
    func receive(_ payload: SecurePayload, from deviceID: String, session: SessionInfo) -> Bool {
        if let groupID = payload.conversationID {
            return receiveGroupMessage(payload, in: groupID, from: deviceID)
        }
        var text = payload.text ?? ""
        var isRequest = false
        switch session.trust {
        case .unknown:
            guard contact(deviceID) == nil else { return false }
            makeRoomForNewRequest()
            let request = Contact(deviceID: deviceID, publicKey: session.publicKey,
                                  deviceName: session.name.isEmpty ? nil : session.name,
                                  isRequest: true, now: clock())
            request.caps = session.caps
            request.lastSeenAt = clock()
            context.insert(request)
            isRequest = true
        case .provisional:
            guard let request = contact(deviceID) else { return false }
            isRequest = request.isRequest
        case .pinned:
            break
        case .quarantined, .refused:
            return false
        }
        if isRequest {
            text = Self.truncate(text, maxBytes: Self.maxRequestTextBytes)
        }
        let conversation = ensureDirectConversation(with: deviceID)
        if isRequest { trimRequestMessages(in: conversation.id) }
        let lamport = payload.lamport ?? (conversation.lamport + 1)
        conversation.lamport = max(conversation.lamport, lamport)
        let message = Message(id: payload.id, conversationID: conversation.id, senderID: deviceID,
                              lamport: lamport, text: text, isWhisper: payload.isWhisper,
                              timestamp: clock(), status: .delivered)
        context.insert(message)
        conversation.lastActivityAt = clock()
        save()
        ui?.incomingMessage(in: conversation.id, isRequest: isRequest)
        return true
    }

    private func receiveGroupMessage(_ payload: SecurePayload, in groupID: UUID, from deviceID: String) -> Bool {
        guard let conversation = conversation(groupID), conversation.isGroup,
              !conversation.removedSelf, conversation.memberIDs.contains(deviceID) else { return false }
        let lamport = payload.lamport ?? (conversation.lamport + 1)
        let message = Message(id: payload.id, conversationID: groupID, senderID: deviceID,
                              lamport: lamport, text: payload.text ?? "", isWhisper: payload.isWhisper,
                              timestamp: clock(), status: .delivered)
        message.arrivedLate = lamport < conversation.lamport
        conversation.lamport = max(conversation.lamport, lamport)
        conversation.lastActivityAt = clock()
        context.insert(message)
        save()
        ui?.incomingMessage(in: groupID, isRequest: false)
        return true
    }

    /// At most 20 requests: the oldest goes first.
    private func makeRoomForNewRequest() {
        let requests = self.requests()
        guard requests.count >= Self.maxRequests else { return }
        for old in requests.prefix(requests.count - Self.maxRequests + 1) {
            delete(old)
        }
    }

    /// At most 50 messages per request: the oldest go first.
    private func trimRequestMessages(in conversationID: UUID) {
        let existing = messages(in: conversationID)
        guard existing.count >= Self.maxMessagesPerRequest else { return }
        for old in existing.prefix(existing.count - Self.maxMessagesPerRequest + 1) {
            if let file = old.attachmentFile { attachments.remove(fileName: file) }
            context.delete(old)
        }
    }

    func requests() -> [Contact] {
        return ((try? context.fetch(Queries.requestContacts())) ?? []).filter {
            $0.introducedBy == nil || conversation(Conversation.directID(me, $0.deviceID)) != nil
        }
    }

    /// Cuts at the last whole character that fits in `maxBytes` of UTF-8.
    static func truncate(_ text: String, maxBytes: Int) -> String {
        guard text.utf8.count > maxBytes else { return text }
        var out = ""
        var bytes = 0
        for character in text {
            let size = String(character).utf8.count
            if bytes + size > maxBytes { break }
            out.append(character)
            bytes += size
        }
        return out
    }

    // MARK: - Sending

    @discardableResult
    func send(text: String, whisper: Bool, in conversationID: UUID) -> Message? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let conversation = conversation(conversationID),
              !conversation.removedSelf else { return nil }
        conversation.lamport += 1
        let message = Message(conversationID: conversationID, senderID: me, lamport: conversation.lamport,
                              text: trimmed, isWhisper: whisper, timestamp: clock(), status: .queued)
        context.insert(message)
        conversation.lastActivityAt = clock()
        save()
        let payload = SecurePayload(kind: .message, id: message.id, text: trimmed, isWhisper: whisper,
                                    conversationID: conversation.isGroup ? conversationID : nil,
                                    lamport: conversation.lamport)
        router.enqueue(payload, messageID: message.id, conversationID: conversationID,
                       recipients: recipients(of: conversation))
        lastTypingSentAt[conversationID] = nil
        return message
    }

    // MARK: - Editing

    /// Whether this Mac may edit a message: your own text, in a chat
    /// you're still in.
    func canEdit(_ message: Message) -> Bool {
        guard message.senderID == me, !message.isSystem, !message.isAttachment,
              let conversation = conversation(message.conversationID) else { return false }
        return !conversation.removedSelf
    }

    /// Changes the text of a message you sent and tells everyone in the
    /// chat. Rows that haven't gone out yet carry the new text too.
    @discardableResult
    func edit(_ messageID: UUID, to text: String) -> Bool {
        guard let message = messages(id: messageID).first(where: { $0.senderID == me }), canEdit(message),
              let clean = MessageEdits.validText(text), clean != message.text,
              let conversation = conversation(message.conversationID) else { return false }
        let now = clock()
        message.text = clean
        edits.record(messageID, at: now)
        save()
        router.rewriteOpenRows(messageID: messageID, text: clean)
        let payload = SecurePayload(kind: .edit, text: clean, isWhisper: message.isWhisper,
                                    sentAt: now.timeIntervalSince1970,
                                    conversationID: conversation.isGroup ? conversation.id : nil,
                                    editOf: messageID)
        router.enqueue(payload, messageID: payload.id, conversationID: conversation.id,
                       recipients: recipients(of: conversation))
        return true
    }

    /// An `edit` from `deviceID`. Returns whether to ack it: false only
    /// while the message it edits hasn't arrived yet, so it's sent again.
    func receiveEdit(_ payload: SecurePayload, from deviceID: String) -> Bool {
        guard let target = payload.editOf, let text = payload.text.flatMap(MessageEdits.validText) else { return true }
        let conversationID = payload.conversationID ?? Conversation.directID(me, deviceID)
        let candidates = messages(id: target)
        guard !candidates.isEmpty else { return false }
        guard let message = candidates.first(where: { $0.senderID == deviceID && $0.conversationID == conversationID }),
              !message.isSystem, !message.isAttachment else { return true }
        if payload.conversationID != nil, !isMember(deviceID, of: conversationID) { return true }
        if edits.record(target, at: Date(timeIntervalSince1970: payload.sentAt)) {
            message.text = text
            save()
        }
        return true
    }

    private func messages(id: UUID) -> [Message] {
        (try? context.fetch(Queries.messages(id: id))) ?? []
    }

    func recipients(of conversation: Conversation) -> [String] {
        conversation.memberIDs.filter { $0 != me }
    }

    enum FileCheck: Error, Equatable { case folder, tooLarge, unreadable }

    /// Today's checks, in order, each with its banner text.
    nonisolated static func check(_ url: URL, limit: Int) -> FileCheck? {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .isReadableKey])
        if values?.isDirectory == true { return .folder }
        if let size = values?.fileSize, size > limit { return .tooLarge }
        guard let size = values?.fileSize, size > 0, values?.isReadable != false,
              FileManager.default.isReadableFile(atPath: url.path) else { return .unreadable }
        return nil
    }

    @discardableResult
    func sendFile(url: URL, whisper: Bool = false, in conversationID: UUID) async -> Message? {
        guard let conversation = conversation(conversationID), !conversation.removedSelf else { return nil }
        let name = url.lastPathComponent
        let limit = conversation.isGroup ? FileTransferConfig.groupMaxFileBytes : FileTransferConfig.maxFileBytes
        let id = UUID()
        let store = attachments
        let outcome: Result<(String, Int), FileCheck> = await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let problem = ConversationService.check(url, limit: limit) { return .failure(problem) }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard let stored = try? store.store(copying: url, preferredName: name, id: id) else {
                return .failure(.unreadable)
            }
            return .success((stored, size))
        }.value

        let stored: String
        let size: Int
        switch outcome {
        case .success(let result):
            (stored, size) = result
        case .failure(.folder):
            ui?.showError("Folders can't be sent — compress \"\(name)\" first.")
            return nil
        case .failure(.tooLarge):
            ui?.showError("\"\(name)\" is larger than \(limit / 1024 / 1024) MB.")
            return nil
        case .failure(.unreadable):
            ui?.showError("Couldn't read \"\(name)\".")
            return nil
        }
        guard let live = self.conversation(conversationID) else { return nil }
        live.lamport += 1
        let message = Message(id: id, conversationID: conversationID, senderID: me, lamport: live.lamport,
                              text: "", isWhisper: whisper, timestamp: clock(), status: .queued)
        message.attachmentName = name
        message.attachmentFile = stored
        message.attachmentSize = size
        context.insert(message)
        live.lastActivityAt = clock()
        save()
        let template = SecurePayload(kind: .fileStart, id: id, isWhisper: whisper, fileName: name,
                                     fileSize: size,
                                     conversationID: live.isGroup ? conversationID : nil,
                                     lamport: live.lamport)
        router.enqueueFile(template, messageID: id, conversationID: conversationID,
                           recipients: recipients(of: live))
        return message
    }

    func sendNudge(in conversationID: UUID) async {
        guard let conversation = conversation(conversationID), !conversation.removedSelf else { return }
        let payload = SecurePayload(kind: .nudge, conversationID: conversation.isGroup ? conversationID : nil)
        for recipient in recipients(of: conversation) {
            await router.sendLive(payload, to: recipient)
        }
    }

    /// Typing: send on change, at most every 2.5 s; the receiver expires
    /// it after 4 s.
    func typingChanged(_ draft: String, in conversationID: UUID) async {
        guard let conversation = conversation(conversationID), !conversation.removedSelf else { return }
        let isTyping = !draft.isEmpty
        if !isTyping {
            guard lastTypingSentAt[conversationID] != nil else { return }
            lastTypingSentAt[conversationID] = nil
        } else {
            let now = clock()
            if let last = lastTypingSentAt[conversationID], now.timeIntervalSince(last) < 2.5 { return }
            lastTypingSentAt[conversationID] = now
        }
        let payload = SecurePayload(kind: .typing, isTyping: isTyping,
                                    conversationID: conversation.isGroup ? conversationID : nil)
        for recipient in recipients(of: conversation) {
            await router.sendLive(payload, to: recipient)
        }
    }

    /// Live typing in a direct chat: tells the peer whether Live is on and,
    /// while it is, the draft as it stands. Never sent in groups.
    func sendLive(on: Bool, draft: String?, in conversationID: UUID) async {
        guard let conversation = conversation(conversationID), !conversation.isGroup else { return }
        let text = draft.map { String($0.prefix(PlaceRules.maxPostLength)) }
        let payload = SecurePayload(kind: .typing, isTyping: !(text ?? "").isEmpty, liveOn: on,
                                    liveDraft: on ? text : nil)
        for recipient in recipients(of: conversation) {
            await router.sendLive(payload, to: recipient)
        }
    }

    // MARK: - Incoming files

    /// Creates (or reuses) the receiving `Message`. `false` refuses.
    func beginIncomingFile(_ fileStart: SecurePayload, from session: SessionInfo) -> Bool {
        let conversationID = fileStart.conversationID ?? Conversation.directID(me, session.deviceID)
        if let existing = message(fileStart.id) {
            guard existing.conversationID == conversationID, existing.senderID == session.deviceID else {
                return false
            }
            existing.status = .receiving
            save()
            ui?.fileProgress(messageID: existing.id, fraction: 0)
            return true
        }
        let conversation: Conversation
        if fileStart.conversationID != nil {
            guard let group = self.conversation(conversationID), group.isGroup, !group.removedSelf else { return false }
            conversation = group
        } else {
            conversation = ensureDirectConversation(with: session.deviceID)
        }
        let lamport = fileStart.lamport ?? (conversation.lamport + 1)
        let message = Message(id: fileStart.id, conversationID: conversationID, senderID: session.deviceID,
                              lamport: lamport, text: "", isWhisper: fileStart.isWhisper,
                              timestamp: clock(), status: .receiving)
        message.arrivedLate = conversation.isGroup && lamport < conversation.lamport
        conversation.lamport = max(conversation.lamport, lamport)
        message.attachmentName = AttachmentStore.sanitized(fileStart.fileName ?? "file")
        message.attachmentSize = fileStart.fileSize
        conversation.lastActivityAt = clock()
        context.insert(message)
        save()
        ui?.fileProgress(messageID: message.id, fraction: 0)
        return true
    }

    func fileProgress(id: UUID, fraction: Double) {
        ui?.fileProgress(messageID: id, fraction: fraction)
    }

    func fileComplete(id: UUID, url: URL) {
        guard let message = message(id), message.senderID != me else { return }
        message.attachmentFile = url.lastPathComponent
        message.status = .delivered
        save()
        ui?.fileProgress(messageID: id, fraction: 1)
        ui?.incomingMessage(in: message.conversationID, isRequest: false)
    }

    func fileFailed(id: UUID) {
        guard let message = message(id), message.senderID != me, message.attachmentFile == nil else { return }
        message.status = .failed
        save()
    }

    func setStatus(_ status: MessageStatus, for id: UUID) {
        guard let message = message(id) else { return }
        message.status = status
        save()
    }

    // MARK: - Contacts

    func rename(_ contact: Contact, to alias: String) {
        let trimmed = alias.trimmingCharacters(in: .whitespaces)
        contact.alias = trimmed.isEmpty ? nil : trimmed
        save()
    }

    /// Deletes the contact, its direct conversation, its messages and
    /// their attachment files, and its outbox rows.
    func delete(_ contact: Contact) {
        let deviceID = contact.deviceID
        let directID = Conversation.directID(me, deviceID)
        for message in messages(in: directID) {
            if let file = message.attachmentFile { attachments.remove(fileName: file) }
            context.delete(message)
        }
        if let direct = conversation(directID) { context.delete(direct) }
        router.deleteRows(to: deviceID)
        context.delete(contact)
        save()
    }

    func decline(_ contact: Contact) {
        delete(contact)
    }

    func deleteConversation(_ conversation: Conversation) {
        for message in messages(in: conversation.id) {
            if let file = message.attachmentFile { attachments.remove(fileName: file) }
            context.delete(message)
        }
        if conversation.isGroup { router.cancelAllRows(in: conversation.id) }
        context.delete(conversation)
        save()
    }

    // MARK: - Groups (Technical Plan §7)

    @discardableResult
    func createGroup(title: String, members: [String]) throws -> Conversation {
        let others = Array(Set(members.filter { $0 != me })).sorted()
        guard others.count <= Self.maxGroupOthers else { throw GroupError.tooManyMembers }
        for deviceID in others {
            guard let contact = contact(deviceID), !contact.isRequest else { throw GroupError.notAContact(deviceID) }
        }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = Conversation(id: UUID(), kind: .group, title: trimmed.isEmpty ? "Group" : trimmed,
                                 adminID: me, epoch: 1, memberIDs: [me] + others, now: clock())
        context.insert(group)
        save()
        addSystemLine("You created \(group.title ?? "the group")", in: group.id)
        sendRoster(of: group, to: others)
        return group
    }

    func addMember(_ deviceID: String, to group: Conversation) throws {
        guard group.isGroup, group.adminID == me else { throw GroupError.notAdmin }
        guard let contact = contact(deviceID), !contact.isRequest else { throw GroupError.notAContact(deviceID) }
        guard !group.memberIDs.contains(deviceID) else { return }
        guard group.memberIDs.count < RosterReducer.maxMembers else { throw GroupError.tooManyMembers }
        group.memberIDs.append(deviceID)
        group.epoch += 1
        save()
        addSystemLine("You added \(contact.displayName)", in: group.id)
        sendRoster(of: group, to: recipients(of: group))
    }

    func removeMember(_ deviceID: String, from group: Conversation, left: Bool = false) throws {
        guard group.isGroup, group.adminID == me else { throw GroupError.notAdmin }
        guard deviceID != me, group.memberIDs.contains(deviceID) else { return }
        let name = displayName(for: deviceID)
        router.cancelRows(to: deviceID, in: group.id)
        group.memberIDs.removeAll { $0 == deviceID }
        group.epoch += 1
        save()
        addSystemLine(left ? "\(name) left" : "You removed \(name)", in: group.id)
        // The removed member gets the roster too, so their copy becomes read-only.
        sendRoster(of: group, to: recipients(of: group) + (left ? [] : [deviceID]))
    }

    func leave(_ group: Conversation) throws {
        guard group.isGroup else { return }
        guard group.adminID != me else { throw GroupError.adminCannotLeave }
        group.removedSelf = true
        save()
        addSystemLine("You left", in: group.id)
        router.cancelAllRows(in: group.id)
        if let admin = group.adminID {
            let payload = SecurePayload(kind: .leave, conversationID: group.id)
            router.enqueue(payload, messageID: payload.id, conversationID: group.id, recipients: [admin])
        }
    }

    /// After accepting a member's new key, the admin re-sends rosters.
    func reissueRosters(forMember deviceID: String) {
        for group in groups(sharedWith: deviceID) where group.adminID == me {
            group.epoch += 1
            save()
            sendRoster(of: group, to: recipients(of: group))
        }
    }

    func rosterPayload(of group: Conversation) -> RosterPayload {
        let members = group.memberIDs.compactMap { deviceID -> RosterMember? in
            if deviceID == me {
                return RosterMember(deviceID: me, publicKey: identity.publicKey, name: identity.displayName)
            }
            guard let contact = contact(deviceID) else { return nil }
            return RosterMember(deviceID: deviceID, publicKey: contact.publicKey,
                                name: contact.deviceName ?? contact.displayName)
        }
        return RosterPayload(epoch: group.epoch, title: group.title ?? "Group", adminID: group.adminID ?? me,
                             isRoom: false, durationSeconds: nil, members: members)
    }

    private func sendRoster(of group: Conversation, to recipients: [String]) {
        let payload = SecurePayload(kind: .roster, conversationID: group.id, epoch: group.epoch,
                                    roster: rosterPayload(of: group))
        router.enqueue(payload, messageID: payload.id, conversationID: group.id, recipients: recipients)
    }

    /// `roster` and `leave` from a peer.
    func receiveGroupControl(_ payload: SecurePayload, from session: SessionInfo) {
        switch payload.kind {
        case .roster:
            receiveRoster(payload, from: session)
        case .leave:
            guard let groupID = payload.conversationID, let group = conversation(groupID),
                  group.adminID == me, session.trust == .pinned else { return }
            try? removeMember(session.deviceID, from: group, left: true)
        default:
            return
        }
    }

    @discardableResult
    func receiveRoster(_ payload: SecurePayload, from session: SessionInfo) -> RosterDecision {
        guard let roster = payload.roster, let groupID = payload.conversationID else {
            return .reject(.senderNotContact)
        }
        let sender = contact(session.deviceID)
        let existing = conversation(groupID)
        if let existing, !existing.isGroup { return .reject(.senderNotContact) }
        let rosterContext = RosterContext(
            senderDeviceID: session.deviceID,
            senderSessionKey: session.publicKey,
            senderIsContact: sender != nil && sender?.isRequest == false && session.trust == .pinned,
            pinnedAdminKey: existing?.adminID.flatMap { contact($0)?.publicKey },
            current: existing.map { (epoch: $0.epoch, adminID: $0.adminID ?? "", memberIDs: $0.memberIDs) },
            localDeviceID: me)
        let decision = RosterReducer.apply(roster, rosterContext)
        let adminName = sender?.displayName ?? "The admin"
        switch decision {
        case .reject:
            break
        case .create:
            let group = Conversation(id: groupID, kind: .group, title: roster.title, adminID: roster.adminID,
                                     epoch: roster.epoch, memberIDs: roster.members.map(\.deviceID), now: clock())
            context.insert(group)
            save()
            let introduced = introduce(roster.members, admin: roster.adminID)
            addSystemLine("\(adminName) added you to \(roster.title)", in: groupID)
            for deviceID in introduced {
                addSystemLine("\(adminName) added \(displayName(for: deviceID)) (key vouched for by \(adminName))",
                              in: groupID)
            }
            router.groupRosterApplied(groupID)
        case .update(let added, let removed):
            guard let group = existing else { break }
            group.epoch = roster.epoch
            group.title = roster.title
            group.memberIDs = roster.members.map(\.deviceID)
            save()
            let introduced = Set(introduce(roster.members.filter { added.contains($0.deviceID) },
                                           admin: roster.adminID))
            for deviceID in added where deviceID != me {
                let suffix = introduced.contains(deviceID) ? " (key vouched for by \(adminName))" : ""
                addSystemLine("\(adminName) added \(displayName(for: deviceID))\(suffix)", in: groupID)
            }
            for deviceID in removed {
                router.cancelRows(to: deviceID, in: groupID)
                addSystemLine("\(displayName(for: deviceID)) was removed", in: groupID)
            }
            router.groupRosterApplied(groupID)
        case .removedSelf:
            guard let group = existing else { break }
            group.epoch = roster.epoch
            group.memberIDs = roster.members.map(\.deviceID)
            group.removedSelf = true
            save()
            router.cancelAllRows(in: groupID)
            addSystemLine("You were removed", in: groupID)
        }
        return decision
    }

    /// Creates contacts for members this Mac has not met (`introducedBy`);
    /// a roster key that differs from an existing pin becomes a pending key.
    /// Returns the newly introduced device IDs.
    private func introduce(_ members: [RosterMember], admin: String) -> [String] {
        var introduced: [String] = []
        for member in members where member.deviceID != me && member.deviceID != admin {
            if let known = contact(member.deviceID) {
                if known.publicKey != member.publicKey, !(known.isRequest && known.introducedBy == nil) {
                    router.recordPendingKey(member.publicKey, for: known)
                }
                continue
            }
            let contact = Contact(deviceID: member.deviceID, publicKey: member.publicKey,
                                  deviceName: member.name, isRequest: true, introducedBy: admin, now: clock())
            context.insert(contact)
            introduced.append(member.deviceID)
        }
        save()
        return introduced
    }

    private func save() {
        try? context.save()
    }

    // MARK: - Rooms (Technical Plan §9, design item 46)

    struct RoomCreation {
        let id: UUID
        /// Chosen contacts that can't join (no `rooms` capability).
        let needsUpdate: [String]
    }

    /// Creates a room in memory and sends its roster live to each chosen
    /// contact that has the `rooms` capability. Nothing is written to disk.
    @discardableResult
    func createRoom(title: String = "Room", members: [String], durationSeconds: Int?) async -> RoomCreation? {
        guard let rooms else { return nil }
        let chosen = Array(Set(members.filter { $0 != me })).sorted().prefix(Self.maxGroupOthers)
        var roster = [RosterMember(deviceID: me, publicKey: identity.publicKey, name: identity.displayName)]
        var needsUpdate: [String] = []
        for deviceID in chosen {
            guard let contact = contact(deviceID), !contact.isRequest else { continue }
            let caps = router.session(forDevice: deviceID)?.caps ?? contact.caps
            guard caps.contains(Capability.rooms.rawValue) else {
                needsUpdate.append(contact.displayName)
                continue
            }
            roster.append(RosterMember(deviceID: deviceID, publicKey: contact.publicKey,
                                       name: contact.deviceName ?? contact.displayName))
        }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = UUID()
        let room = Room(id: id, creatorID: me, title: trimmed.isEmpty ? "Room" : trimmed, members: roster,
                        endsAt: durationSeconds.map { clock().addingTimeInterval(TimeInterval($0)) })
        rooms.insert(room)
        let payload = SecurePayload(kind: .roster, conversationID: id, epoch: 1,
                                    roster: RosterPayload(epoch: 1, title: room.title, adminID: me, isRoom: true,
                                                          durationSeconds: durationSeconds, members: roster))
        for member in roster where member.deviceID != me {
            await router.sendRoom(payload, to: member)
        }
        return RoomCreation(id: id, needsUpdate: needsUpdate)
    }

    /// Text only, live only, never acked. A member with no session marks
    /// the message "not delivered".
    @discardableResult
    func sendRoomMessage(_ text: String, in roomID: UUID) async -> RoomMessage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let rooms, let room = rooms.rooms[roomID],
              let message = rooms.append(text: trimmed, from: me, to: roomID, now: clock()) else { return nil }
        let payload = SecurePayload(kind: .message, id: message.id, text: trimmed,
                                    conversationID: roomID, lamport: message.lamport)
        var delivered = true
        for member in room.members where member.deviceID != me {
            let sent = await router.sendRoom(payload, to: member)
            if !sent { delivered = false }
        }
        if !delivered { rooms.markNotDelivered(message.id, in: roomID) }
        return rooms.rooms[roomID]?.messages.first { $0.id == message.id }
    }

    /// The creator ends the room for everyone; anyone else just leaves it here.
    func endRoom(_ roomID: UUID) async {
        guard let rooms, let room = rooms.end(roomID) else { return }
        guard room.creatorID == me else { return }
        let payload = SecurePayload(kind: .roomEnd, conversationID: roomID)
        for member in room.members where member.deviceID != me {
            await router.sendRoom(payload, to: member)
        }
    }

    /// On quit: end the rooms this Mac created, then forget all rooms.
    func endAllRooms() async {
        guard let rooms else { return }
        for room in rooms.sortedRooms where room.creatorID == me {
            await endRoom(room.id)
        }
        rooms.removeAll()
    }
}
