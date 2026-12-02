import Foundation
import SwiftData
import Observation
import AppKit

/// UI state only (design item 19). Receive and send logic lives in
/// `ConversationService` and `MessageRouter`; network events arrive here
/// through `UIEventSink`.
@MainActor
@Observable
final class IrisViewModel: UIEventSink {

    // MARK: Observable UI state

    /// Reachable peers by peer ID. Absent ⇒ offline.
    private(set) var presence: [String: PeerPresence] = [:]
    private(set) var nudgePulse = 0
    private(set) var activeNudge: String?
    private(set) var errorBanner: String?
    private(set) var transferProgress: [UUID: Double] = [:]
    /// Device IDs typing, per conversation.
    private(set) var typing: [UUID: Set<String>] = [:]
    private(set) var unreadCounts: [UUID: Int] = [:]
    /// Bumped on pending-key changes so banners refresh.
    private(set) var pendingKeyRevision = 0
    /// The Nearby row being opened (spinner).
    private(set) var openingPeerID: String?

    var selectedConversationID: UUID? {
        didSet { if let id = selectedConversationID { unreadCounts[id] = nil } }
    }
    /// The peer ID VerifyView is shown for.
    var verifySheetPeerID: String?
    /// Sheets opened by commands (Phase 4).
    var activeSheet: Sheet?
    var paletteVisible = false
    /// Set by `ChatView` when `/send` asks for the file picker.
    var filePickerRequest = 0
    /// Bumped by Conversation › Device Info (⌘I); the open chat shows it.
    var deviceInfoRequest = 0
    /// Conversations with Whisper Mode on (Conversation › Whisper Mode, ⌃⌘W).
    var whisperConversations: Set<UUID> = []
    /// The contact being renamed (Conversation › Rename Device…, ⌘R).
    var renameTarget: Contact?
    /// File › Add Device… (⌘N).
    var showingAddDevice = false
    /// Live typing: chats where I have Live on, chats where the other
    /// person does, and their draft while both are on.
    private(set) var liveMine: Set<UUID> = []
    private(set) var livePeer: Set<UUID> = []
    private(set) var liveDrafts: [UUID: String] = [:]
    @ObservationIgnored private var liveSentAt: [UUID: Date] = [:]
    @ObservationIgnored private var liveFlush: [UUID: Task<Void, Never>] = [:]
    /// Glass drops while Iris is in the background (set by `GlassDrops`).
    @ObservationIgnored var onDrop: (@MainActor (GlassDrop) -> Void)?
    /// A gentle notice (not an error), shown as a toast.
    private(set) var notice: String?
    /// Past Places (⇧⌘P).
    var showingPastPlaces = false
    @ObservationIgnored private var noticeClearTask: Task<Void, Never>?
    @ObservationIgnored private(set) var places: PlaceEngine?

    // MARK: Dependencies

    @ObservationIgnored let identity: Identity
    @ObservationIgnored let router: MessageRouter
    @ObservationIgnored let conversations: ConversationService
    @ObservationIgnored let attachments: AttachmentStore
    @ObservationIgnored let rooms: RoomStore
    @ObservationIgnored var services: AppServices?
    @ObservationIgnored private var nudgeClearTask: Task<Void, Never>?
    @ObservationIgnored private var errorClearTask: Task<Void, Never>?
    @ObservationIgnored private var typingExpiry: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var activeObserver: NSObjectProtocol?

    init(identity: Identity, router: MessageRouter, conversations: ConversationService,
         attachments: AttachmentStore, rooms: RoomStore) {
        self.rooms = rooms
        self.identity = identity
        self.router = router
        self.conversations = conversations
        self.attachments = attachments
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let id = self.selectedConversationID else { return }
                    self.unreadCounts[id] = nil
                }
            }
    }

    var localDeviceID: String { identity.deviceID }
    var localName: String { identity.displayName }
    /// "Your ID": first 8 characters of the peer ID.
    var yourID: String { identity.shortID }

    // MARK: - UIEventSink

    func presenceChanged(_ peers: [PeerPresence]) {
        presence = Dictionary(uniqueKeysWithValues: peers.map { ($0.peerID, $0) })
    }

    func incomingMessage(in conversationID: UUID, isRequest: Bool) {
        guard !isRequest else { return }
        typing[conversationID] = nil
        liveDrafts[conversationID] = nil
        guard conversationID != selectedConversationID || !NSApp.isActive else { return }
        unreadCounts[conversationID, default: 0] += 1
        NSSound(named: "Pop")?.play()
        dropIfShort(in: conversationID)
    }

    func nudgeReceived(from deviceID: String, in conversationID: UUID) {
        nudgePulse += 1
        NSSound(named: "Tink")?.play()
        NSApp.requestUserAttention(.criticalRequest)
        activeNudge = "👋 \(conversations.displayName(for: deviceID)) nudged you"
        nudgeClearTask?.cancel()
        nudgeClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.activeNudge = nil
        }
    }

    func typingChanged(deviceID: String, in conversationID: UUID, isTyping: Bool) {
        let key = "\(conversationID.uuidString)|\(deviceID)"
        typingExpiry[key]?.cancel()
        if isTyping {
            typing[conversationID, default: []].insert(deviceID)
            typingExpiry[key] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                self?.typing[conversationID]?.remove(deviceID)
            }
        } else {
            typing[conversationID]?.remove(deviceID)
        }
    }

    func pendingKeyChanged(deviceID: String) {
        pendingKeyRevision += 1
    }

    func verifyRequested(peerID: String) {
        verifySheetPeerID = peerID
        if !NSApp.isActive { NSApp.requestUserAttention(.criticalRequest) }
    }

    func fileProgress(messageID: UUID, fraction: Double) {
        transferProgress[messageID] = fraction >= 1 ? nil : fraction
    }

    func showError(_ text: String) {
        errorBanner = text
        errorClearTask?.cancel()
        errorClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.errorBanner = nil
        }
    }

    // MARK: - Intents

    /// Returns the new message's ID, for the rainbow arc.
    @discardableResult
    func send(_ text: String, whisper: Bool, in conversationID: UUID) -> UUID? {
        conversations.send(text: text, whisper: whisper, in: conversationID)?.id
    }

    /// Sends and returns the message itself, so a caller can watch its
    /// status without fetching it again.
    func sendMessage(_ text: String, whisper: Bool, in conversationID: UUID) -> Message? {
        conversations.send(text: text, whisper: whisper, in: conversationID)
    }

    // MARK: Editing

    var edits: MessageEdits { conversations.edits }

    func canEdit(_ message: Message) -> Bool { conversations.canEdit(message) }

    func isEdited(_ messageID: UUID) -> Bool { conversations.edits.isEdited(messageID) }

    /// Saves an edit; shows why when it can't be made.
    func edit(_ messageID: UUID, to text: String) {
        guard MessageEdits.validText(text) != nil else {
            showNotice("A message can't be empty or longer than \(MessageEdits.maxLength) characters")
            return
        }
        conversations.edit(messageID, to: text)
    }

    func isDelivered(_ messageID: UUID) -> Bool {
        conversations.message(messageID)?.status == .delivered
    }

    func sendFiles(_ urls: [URL], whisper: Bool, in conversationID: UUID) {
        for url in urls {
            Task { _ = await conversations.sendFile(url: url, whisper: whisper, in: conversationID) }
        }
    }

    func sendNudge(in conversationID: UUID) {
        Task { await conversations.sendNudge(in: conversationID) }
    }

    func draftChanged(_ draft: String, in conversationID: UUID) {
        sendLiveDraft(draft, in: conversationID)
        Task { await conversations.typingChanged(draft, in: conversationID) }
    }

    /// Nearby row: dial, pin on this user action, select the chat.
    func openChat(withPeer peerID: String) {
        guard openingPeerID == nil else { return }
        openingPeerID = peerID
        let name = presence[peerID]?.name ?? "that Mac"
        Task {
            let id = await router.openChat(withPeer: peerID)
            openingPeerID = nil
            if let id {
                selectedConversationID = id
            } else {
                showError("Couldn't reach \(name)")
            }
        }
    }

    /// Connect by IP. Returns the peer ID to verify, or `nil` on failure.
    func connect(toHost host: String, alias: String) async -> String? {
        guard let id = await router.connect(toHost: host) else {
            showError("No Iris found at \(host)")
            return nil
        }
        if let conversation = conversations.conversation(id),
           let deviceID = conversations.peerDeviceID(of: conversation),
           let contact = conversations.contact(deviceID) {
            if !alias.trimmingCharacters(in: .whitespaces).isEmpty {
                conversations.rename(contact, to: alias)
            }
            selectedConversationID = id
            return router.session(forDevice: deviceID)?.peerID
        }
        selectedConversationID = id
        return nil
    }

    func rename(_ contact: Contact, to alias: String) {
        conversations.rename(contact, to: alias)
    }

    func delete(_ contact: Contact) {
        if selectedConversationID == Conversation.directID(localDeviceID, contact.deviceID) {
            selectedConversationID = nil
        }
        conversations.delete(contact)
    }

    func deleteConversation(_ conversation: Conversation) {
        if selectedConversationID == conversation.id { selectedConversationID = nil }
        if !conversation.isGroup, let deviceID = conversations.peerDeviceID(of: conversation),
           let contact = conversations.contact(deviceID) {
            conversations.delete(contact)
        } else {
            conversations.deleteConversation(conversation)
        }
    }

    func accept(_ request: Contact) {
        router.acceptRequest(deviceID: request.deviceID)
        selectedConversationID = Conversation.directID(localDeviceID, request.deviceID)
    }

    func decline(_ request: Contact) {
        if selectedConversationID == Conversation.directID(localDeviceID, request.deviceID) {
            selectedConversationID = nil
        }
        conversations.decline(request)
    }

    /// Opens VerifyView for a device's live session.
    func verify(deviceID: String) {
        guard let session = router.session(forDevice: deviceID) else {
            showError("Not connected — both Macs must be online to verify.")
            return
        }
        verifySheetPeerID = session.peerID
    }

    func createGroup(title: String, members: [String]) {
        do {
            let group = try conversations.createGroup(title: title, members: members)
            selectedConversationID = group.id
        } catch GroupError.tooManyMembers {
            showError("A group can have at most 8 members.")
        } catch {
            showError("Only contacts can be added to a group.")
        }
    }

    func addMember(_ deviceID: String, to group: Conversation) {
        do { try conversations.addMember(deviceID, to: group) } catch { showError("Couldn't add that member.") }
    }

    func removeMember(_ deviceID: String, from group: Conversation) {
        do { try conversations.removeMember(deviceID, from: group) } catch { showError("Only the admin can remove members.") }
    }

    func leave(_ group: Conversation) {
        do { try conversations.leave(group) } catch { showError("The admin can't leave the group yet.") }
    }

    // MARK: - Commands (Phase 4)

    /// What commands see for the current selection.
    func commandContext() -> CommandContext? {
        guard let services else { return nil }
        var context = CommandContext(services: services)
        context.hasRequests = !conversations.requests().isEmpty
        guard let id = selectedConversationID else { return context }
        if let room = rooms.rooms[id] {
            context.roomID = id
            context.isRoomCreator = room.creatorID == localDeviceID
            return context
        }
        guard let conversation = conversations.conversation(id) else { return context }
        context.conversation = conversation
        if conversation.isGroup {
            context.isAdmin = conversation.adminID == localDeviceID
            context.anyMemberOnline = conversation.memberIDs.contains {
                $0 != localDeviceID && router.isOnline(deviceID: $0)
            }
        } else if let deviceID = conversations.peerDeviceID(of: conversation) {
            context.contact = conversations.contact(deviceID)
            context.peerOnline = router.deliverableSession(for: deviceID, group: false) != nil
            let session = router.session(forDevice: deviceID)
            context.sessionPeerID = session?.peerID
            if let peerID = session?.peerID { context.verifyDone = router.verifications[peerID] == .done }
        }
        return context
    }

    /// Runs a command and applies its effect. Returns `true` if it ran.
    @discardableResult
    func run(_ command: Command, argument: String = "") -> Bool {
        guard let context = commandContext() else { return false }
        apply(CommandRegistry.run(command, argument: argument, context: context))
        return command.isAvailable(context)
    }

    /// "/whisper hi" typed in the chat input. Returns `false` if the line is
    /// not a known command (it is then sent as text).
    func runSlashLine(_ line: String) -> Bool {
        guard let parsed = CommandRegistry.parse(line) else { return false }
        run(parsed.0, argument: parsed.1)
        return true
    }

    func apply(_ effect: CommandEffect) {
        switch effect {
        case .none:
            break
        case .showError(let text):
            showError(text)
        case .openSheet(.verify(let peerID)):
            verifySheetPeerID = peerID
        case .openSheet(.filePicker):
            filePickerRequest += 1
        case .openSheet(let sheet):
            activeSheet = sheet
        case .selectConversation(let id):
            selectedConversationID = id
        }
    }

    // MARK: - Rooms (Phase 5)

    func createRoom(title: String, members: [String], durationSeconds: Int?) {
        Task {
            guard let created = await conversations.createRoom(title: title, members: members,
                                                               durationSeconds: durationSeconds) else { return }
            selectedConversationID = created.id
            if !created.needsUpdate.isEmpty {
                showError("Can't join (needs update): \(created.needsUpdate.joined(separator: ", "))")
            }
        }
    }

    func sendRoomMessage(_ text: String, in roomID: UUID) {
        Task { _ = await conversations.sendRoomMessage(text, in: roomID) }
    }

    func endRoom(_ roomID: UUID) {
        if selectedConversationID == roomID { selectedConversationID = nil }
        Task { await conversations.endRoom(roomID) }
    }

    // MARK: - Display helpers

    func title(of conversation: Conversation) -> String {
        conversations.title(of: conversation)
    }

    func displayName(for deviceID: String) -> String {
        conversations.displayName(for: deviceID)
    }

    func isOnline(deviceID: String) -> Bool {
        router.isOnline(deviceID: deviceID)
    }

    func presence(forDevice deviceID: String) -> PeerPresence? {
        guard let session = router.session(forDevice: deviceID) else { return nil }
        return presence[session.peerID]
    }

    private struct PreviewKey: Equatable {
        let activity: Date
        let edits: Int
    }

    @ObservationIgnored private var previewCache: [UUID: (key: PreviewKey, value: (text: String, date: Date)?)] = [:]

    /// `preview(of:)`, fetched again only when the chat has new activity or
    /// something was edited. The Chats column calls this for every row on
    /// every redraw, so it must not hit the store each time.
    func cachedPreview(of conversation: Conversation) -> (text: String, date: Date)? {
        let key = PreviewKey(activity: conversation.lastActivityAt, edits: edits.version)
        if let hit = previewCache[conversation.id], hit.key == key { return hit.value }
        let value = preview(of: conversation.id)
        previewCache[conversation.id] = (key, value)
        return value
    }

    /// One line for the sidebar: the newest message, file or event.
    func preview(of conversationID: UUID) -> (text: String, date: Date)? {
        guard let message = conversations.latestMessage(in: conversationID) else { return nil }
        let text: String
        if let event = message.systemEvent {
            text = event
        } else if message.isWhisper && message.senderID != localDeviceID {
            text = "Whisper"
        } else if let name = message.attachmentName {
            text = message.isImageAttachment ? "Photo" : name
        } else {
            text = message.text
        }
        let prefix = message.senderID == localDeviceID && !message.isSystem ? "You: " : ""
        return (prefix + text, message.timestamp)
    }

    /// A device's short ID, shown under its name: the first 8 characters of its peer ID.
    func shortID(forDevice deviceID: String) -> String {
        if let contact = conversations.contact(deviceID) { return String(contact.peerID.prefix(8)) }
        if let session = router.session(forDevice: deviceID) { return String(session.peerID.prefix(8)) }
        return String(deviceID.prefix(8))
    }

    // MARK: - The place Room

    func attach(_ places: PlaceEngine) {
        self.places = places
        places.onNotice = { [weak self] text in self?.showNotice(text) }
        places.onKnock = { [weak self, weak places] knock in
            guard let self, let room = places?.roster else { return }
            self.showNotice("\(knock.name) wants to join \(room.name)")
            if !NSApp.isActive {
                self.onDrop?(GlassDrop(title: room.name, text: "\(knock.name) wants to join", kind: .knock(knock)))
            }
        }
        places.onPost = { [weak self, weak places] post in
            guard let self, !NSApp.isActive, let room = places?.roster,
                  post.text.count <= GlassDrops.maxLength, self.mentionsMe(post.text) else { return }
            self.onDrop?(GlassDrop(title: "\(post.senderName) in \(room.name)", text: post.text, kind: .roomMention))
        }
    }

    // MARK: - Live typing

    func isLive(_ conversationID: UUID) -> Bool {
        liveMine.contains(conversationID) && livePeer.contains(conversationID)
    }

    /// Whether the other Mac in a direct chat can do Live.
    func canGoLive(_ conversationID: UUID) -> Bool {
        guard let conversation = conversations.conversation(conversationID), !conversation.isGroup,
              let deviceID = conversations.peerDeviceID(of: conversation),
              let session = router.deliverableSession(for: deviceID, group: false) else { return false }
        return session.has(.live)
    }

    func toggleLive(in conversationID: UUID) {
        let on = !liveMine.contains(conversationID)
        if on { liveMine.insert(conversationID) } else { liveMine.remove(conversationID) }
        if !on { liveDrafts[conversationID] = nil }
        Task { await conversations.sendLive(on: on, draft: nil, in: conversationID) }
        if on, !livePeer.contains(conversationID), let conversation = conversations.conversation(conversationID) {
            showNotice("Invited \(title(of: conversation)) to go Live")
        }
    }

    /// Sends the draft at most 5 times a second, always ending on the latest.
    private func sendLiveDraft(_ draft: String, in conversationID: UUID) {
        guard isLive(conversationID) else { return }
        liveFlush[conversationID]?.cancel()
        let now = Date()
        let wait = max(0, 0.2 - now.timeIntervalSince(liveSentAt[conversationID] ?? .distantPast))
        liveFlush[conversationID] = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, let self else { return }
            self.liveSentAt[conversationID] = Date()
            await self.conversations.sendLive(on: true, draft: draft, in: conversationID)
        }
    }

    func liveChanged(deviceID: String, in conversationID: UUID, on: Bool?, draft: String?) {
        if let on {
            if on {
                let wasOn = livePeer.contains(conversationID)
                livePeer.insert(conversationID)
                if !wasOn, !liveMine.contains(conversationID) {
                    showNotice("\(conversations.displayName(for: deviceID)) wants to go Live")
                }
            } else {
                livePeer.remove(conversationID)
                liveDrafts[conversationID] = nil
            }
        }
        if let draft, isLive(conversationID) {
            liveDrafts[conversationID] = draft.isEmpty ? nil : draft
        }
    }

    /// A short text in a direct chat becomes a glass drop.
    private func dropIfShort(in conversationID: UUID) {
        guard !NSApp.isActive, let onDrop,
              let conversation = conversations.conversation(conversationID), !conversation.isGroup,
              let message = conversations.latestMessage(in: conversationID),
              message.senderID != localDeviceID, !message.isWhisper, !message.isAttachment, !message.isSystem,
              message.text.count <= GlassDrops.maxLength else { return }
        onDrop(GlassDrop(title: title(of: conversation), text: message.text, kind: .message(conversationID: conversationID)))
    }

    /// "@Maya" or "@Maya's MacBook" for this Mac's name.
    func mentionsMe(_ text: String) -> Bool {
        let lowered = text.lowercased()
        let first = localName.split(separator: " ").first.map(String.init) ?? localName
        let firstPlain = first.replacingOccurrences(of: "'s", with: "").replacingOccurrences(of: "’s", with: "")
        return [localName, first, firstPlain].contains { !$0.isEmpty && lowered.contains("@" + $0.lowercased()) }
    }

    func showNotice(_ text: String) {
        notice = text
        noticeClearTask?.cancel()
        noticeClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    // MARK: - Menu commands on the open conversation

    /// The selected conversation, unless it's a room.
    var selectedConversation: Conversation? {
        selectedConversationID.flatMap { conversations.conversation($0) }
    }

    /// The other Mac in the selected one-to-one chat.
    var selectedContact: Contact? {
        guard let conversation = selectedConversation, !conversation.isGroup,
              let deviceID = conversations.peerDeviceID(of: conversation) else { return nil }
        return conversations.contact(deviceID)
    }

    /// Whether the selected conversation accepts messages.
    var canMessageSelection: Bool {
        guard let conversation = selectedConversation else { return false }
        return !conversation.removedSelf
    }

    func isWhispering(in conversationID: UUID) -> Bool {
        whisperConversations.contains(conversationID)
    }

    func toggleWhisper(in conversationID: UUID) {
        if whisperConversations.contains(conversationID) {
            whisperConversations.remove(conversationID)
        } else {
            whisperConversations.insert(conversationID)
        }
    }

    func typingNames(in conversationID: UUID) -> [String] {
        (typing[conversationID] ?? []).map(displayName(for:)).sorted()
    }

    // MARK: - Attachments

    func attachmentURL(for message: Message) -> URL? {
        message.attachmentFile.map(attachments.url(for:))
    }

    func openAttachment(_ message: Message) {
        guard let url = attachmentURL(for: message), FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.open(url)
    }

    func revealAttachment(_ message: Message) {
        guard let url = attachmentURL(for: message) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func saveAttachment(_ message: Message) {
        guard let source = attachmentURL(for: message) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = message.attachmentName ?? source.lastPathComponent
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let destination = panel.url else { return }
            try? FileManager.default.removeItem(at: destination)
            try? FileManager.default.copyItem(at: source, to: destination)
        }
    }

    func copyImageAttachment(_ message: Message) {
        guard let url = attachmentURL(for: message), let image = NSImage(contentsOf: url) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }
}
