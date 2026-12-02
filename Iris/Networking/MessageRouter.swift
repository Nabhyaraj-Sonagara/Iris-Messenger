import Foundation
import SwiftData
import Observation

/// How far a live session is trusted (design item 11a).
enum SessionTrust: Equatable, Sendable {
    /// A non-request contact exists for the device ID and the key equals its pin.
    case pinned
    /// No contact exists for the device ID.
    case unknown
    /// A request contact exists for the device ID.
    case provisional
    /// A contact exists but the key differs from its pin; only `verify*`.
    case quarantined
    /// The key is in the contact's `rejectedKeys`.
    case refused
}

struct SessionInfo: Sendable, Equatable {
    let peerID: String
    let deviceID: String
    let name: String
    let publicKey: Data
    let caps: [String]
    let address: String?
    let transcript: Data
    var trust: SessionTrust

    func has(_ capability: Capability) -> Bool { caps.contains(capability.rawValue) }
}

/// Delivery summary of one outgoing message, for bubble tooltips.
struct DeliverySummary: Equatable {
    var acked = 0
    var total = 0
    var needsUpdate: [String] = []
    var blocked = false
}

/// The single owner of key pinning, quarantine, `/verify`, duplicate
/// checks, acks and the durable outbox (Technical Plan §2, §6, §7).
///
/// It consumes the transport's event stream, decides what each payload is
/// allowed to do, and hands messages to `ConversationService` for saving.
@MainActor
@Observable
final class MessageRouter: FileApprover {

    // MARK: Dependencies

    @ObservationIgnored let transport: SessionTransport
    @ObservationIgnored let context: ModelContext
    @ObservationIgnored let identity: Identity
    @ObservationIgnored let attachments: AttachmentStore
    @ObservationIgnored let clock: () -> Date
    @ObservationIgnored weak var conversations: ConversationService?
    @ObservationIgnored weak var ui: UIEventSink?
    /// Rooms (Phase 5): memory only, room-scoped pins.
    @ObservationIgnored weak var rooms: RoomStore?
    /// The place Room (v3).
    @ObservationIgnored weak var places: PlaceEngine?

    // MARK: Tunables (tests shorten them)

    @ObservationIgnored var randomBytes: (Int) -> Data = VerifySession.systemRandomBytes
    @ObservationIgnored var dialTimeout: TimeInterval = 10
    @ObservationIgnored var epochSyncTimeout: TimeInterval = 5
    @ObservationIgnored var defaultPort: UInt16 = 42424

    static let outboxLifetime: TimeInterval = 7 * 24 * 3600
    static let pendingKeyReplaceAfter: TimeInterval = 24 * 3600
    static let reconnectInterval = 30
    static let expiryInterval = 3600

    // MARK: Observable state

    private(set) var sessions: [String: SessionInfo] = [:]
    private(set) var presence: [PeerPresence] = []
    private(set) var verifications: [String: VerifyState] = [:]
    private(set) var codes: [String: [String]] = [:]
    /// Bumped whenever a payload arrives from a peer (the Nearby avatar ripple).
    private(set) var pulses: [String: Int] = [:]

    // MARK: Private state

    @ObservationIgnored private var verifySessions: [String: VerifySession] = [:]
    @ObservationIgnored private(set) var lastSeen: [String: Date] = [:]
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var flushing: Set<String> = []
    @ObservationIgnored private var reflush: Set<String> = []
    @ObservationIgnored private var peerEpochs: [String: [EpochEntry]] = [:]
    @ObservationIgnored private(set) var pausedGroups: Set<UUID> = []
    @ObservationIgnored private var awaitedHosts: Set<String> = []
    @ObservationIgnored private var openedFromHost: [String: String] = [:]
    /// Bumped on every `sessionOpened`, so a `sent` row is resent once per
    /// new session, never twice on the same one.
    @ObservationIgnored private var sessionGeneration: [String: Int] = [:]
    @ObservationIgnored private var sentOnSession: [UUID: String] = [:]

    init(transport: SessionTransport, context: ModelContext, identity: Identity,
         attachments: AttachmentStore, clock: @escaping () -> Date = Date.init) {
        self.transport = transport
        self.context = context
        self.identity = identity
        self.attachments = attachments
        self.clock = clock
    }

    /// Starts consuming transport events and the timers. Call once, after
    /// `conversations` and `ui` are set.
    func start() {
        guard eventTask == nil else { return }
        resetBlockedRows()
        expireRows()
        let stream = transport.events
        eventTask = Task { [weak self] in
            for await event in stream {
                guard let self else { return }
                await self.handle(event)
            }
        }
        timerTask = Task { [weak self] in
            var seconds = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                seconds += 1
                self.verifyTick()
                self.roomTick()
                await self.places?.tick()
                if seconds % Self.reconnectInterval == 0 { await self.reconnectTick() }
                if seconds % Self.expiryInterval == 0 { self.expireRows() }
            }
        }
    }

    func stop() {
        eventTask?.cancel()
        timerTask?.cancel()
        eventTask = nil
        timerTask = nil
    }

    // MARK: - Session table

    func session(forPeer peerID: String) -> SessionInfo? { sessions[peerID] }

    /// Prefers a pinned session when a device has several.
    func session(forDevice deviceID: String) -> SessionInfo? {
        let matches = sessions.values.filter { $0.deviceID == deviceID }
        return matches.first { $0.trust == .pinned } ?? matches.first
    }

    func isOnline(deviceID: String) -> Bool {
        sessions.values.contains { $0.deviceID == deviceID && $0.trust != .refused }
    }

    /// The session a payload to `deviceID` may use: the pinned key, or —
    /// for group traffic — the roster key of an introduced member.
    func deliverableSession(for deviceID: String, group: Bool) -> SessionInfo? {
        if let pinned = sessions.values.first(where: { $0.deviceID == deviceID && $0.trust == .pinned }) {
            return pinned
        }
        guard group, let contact = fetchContact(deviceID), contact.introducedBy != nil else { return nil }
        return sessions.values.first {
            $0.deviceID == deviceID && $0.trust == .provisional && $0.publicKey == contact.publicKey
        }
    }

    // MARK: - Events

    func handle(_ event: NetworkEvent) async {
        switch event {
        case .presence(let list):
            presence = list
            for peer in list { lastSeen[peer.peerID] = clock() }
            ui?.presenceChanged(list)
        case let .sessionOpened(peerID, deviceID, name, publicKey, caps, address, transcript):
            await sessionOpened(SessionInfo(peerID: peerID, deviceID: deviceID, name: name,
                                            publicKey: publicKey, caps: caps, address: address,
                                            transcript: transcript, trust: .unknown))
        case .sessionClosed(let peerID):
            sessionClosed(peerID)
        case let .payload(peerID, payload):
            await receive(payload, fromPeer: peerID)
        case let .fileProgress(id, fraction):
            conversations?.fileProgress(id: id, fraction: fraction)
        case let .fileComplete(_, id, url):
            conversations?.fileComplete(id: id, url: url)
        case .fileFailed(let id):
            conversations?.fileFailed(id: id)
        }
    }

    private func sessionOpened(_ opened: SessionInfo) async {
        var info = opened
        lastSeen[info.peerID] = clock()
        sessionGeneration[info.peerID, default: 0] += 1
        let contact = fetchContact(info.deviceID)
        info.trust = evaluateTrust(info, contact: contact)
        if info.trust == .refused {
            sessions[info.peerID] = nil
            await transport.close(peerID: info.peerID)
            return
        }
        sessions[info.peerID] = info
        if let contact {
            contact.caps = info.caps
            contact.lastSeenAt = clock()
            if !info.name.isEmpty { contact.deviceName = info.name }
            if info.trust == .pinned, contact.lastKnownAddress != nil, let address = info.address {
                contact.lastKnownAddress = address
            }
        }
        save()
        if let address = info.address, awaitedHosts.contains(address) {
            openedFromHost[address] = info.peerID
        }
        if deliverableSession(for: info.deviceID, group: true)?.peerID == info.peerID {
            let peerID = info.peerID
            Task { await self.syncAndFlush(peerID: peerID) }
        }
    }

    /// Applies the trust table and records pending keys.
    private func evaluateTrust(_ info: SessionInfo, contact: Contact?) -> SessionTrust {
        guard let contact else { return .unknown }
        if contact.rejectedKeys.contains(info.publicKey) { return .refused }
        if contact.isRequest, contact.introducedBy == nil {
            if contact.publicKey != info.publicKey {
                contact.pin(info.publicKey)
                conversations?.addSystemLine("This Mac's key changed before you accepted",
                                             in: Conversation.directID(identity.deviceID, contact.deviceID))
            }
            return .provisional
        }
        if contact.publicKey == info.publicKey {
            if contact.pendingPublicKey != nil {
                // The pinned key reconnected: clear the pending item.
                contact.pendingPublicKey = nil
                contact.pendingSince = nil
                ui?.pendingKeyChanged(deviceID: contact.deviceID)
            }
            return contact.isRequest ? .provisional : .pinned
        }
        recordPendingKey(info.publicKey, for: contact)
        return .quarantined
    }

    /// One pending key per contact; a different one replaces it only after 24 h.
    func recordPendingKey(_ key: Data, for contact: Contact) {
        guard !contact.rejectedKeys.contains(key), key != contact.publicKey else { return }
        if let pending = contact.pendingPublicKey {
            guard pending != key,
                  let since = contact.pendingSince,
                  clock().timeIntervalSince(since) >= Self.pendingKeyReplaceAfter else { return }
        }
        contact.pendingPublicKey = key
        contact.pendingSince = clock()
        save()
        ui?.pendingKeyChanged(deviceID: contact.deviceID)
    }

    private func sessionClosed(_ peerID: String) {
        sessions[peerID] = nil
        peerEpochs[peerID] = nil
        if var verify = verifySessions[peerID] {
            verify.disconnect()
            store(verify, for: peerID)
        }
    }

    // MARK: - User actions that pin

    /// Nearby shelf. Dials if needed, waits up to `dialTimeout`.
    func openChat(withPeer peerID: String) async -> UUID? {
        if sessions[peerID] == nil {
            await transport.dial(peerID: peerID)
            await waitUntil { self.sessions[peerID] != nil }
        }
        guard let info = sessions[peerID] else { return nil }
        return pinFromUserAction(info, host: nil)
    }

    /// Connect by IP: waits for the next session from that dial.
    func connect(toHost host: String) async -> UUID? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        openedFromHost[trimmed] = nil
        awaitedHosts.insert(trimmed)
        defer { awaitedHosts.remove(trimmed) }
        await transport.connect(toHost: trimmed, port: defaultPort)
        await waitUntil { self.openedFromHost[trimmed] != nil }
        guard let peerID = openedFromHost.removeValue(forKey: trimmed),
              let info = sessions[peerID] else { return nil }
        return pinFromUserAction(info, host: trimmed)
    }

    private func pinFromUserAction(_ info: SessionInfo, host: String?) -> UUID? {
        let directID = Conversation.directID(identity.deviceID, info.deviceID)
        switch info.trust {
        case .unknown:
            let contact = Contact(deviceID: info.deviceID, publicKey: info.publicKey,
                                  deviceName: info.name.isEmpty ? nil : info.name, now: clock())
            contact.caps = info.caps
            contact.lastSeenAt = clock()
            contact.lastKnownAddress = host
            context.insert(contact)
            sessions[info.peerID]?.trust = .pinned
        case .pinned:
            if let host { fetchContact(info.deviceID)?.lastKnownAddress = host }
        case .provisional:
            acceptRequest(deviceID: info.deviceID)
            if let host { fetchContact(info.deviceID)?.lastKnownAddress = host }
        case .quarantined:
            break
        case .refused:
            return nil
        }
        _ = conversations?.ensureDirectConversation(with: info.deviceID)
        save()
        scheduleFlush(info.deviceID)
        return directID
    }

    /// Accept a Request: its provisional key becomes the pin.
    func acceptRequest(deviceID: String) {
        guard let contact = fetchContact(deviceID), contact.isRequest else { return }
        contact.isRequest = false
        for (peerID, info) in sessions where info.deviceID == deviceID {
            sessions[peerID]?.trust = info.publicKey == contact.publicKey ? .pinned : .quarantined
        }
        save()
        scheduleFlush(deviceID)
    }

    // MARK: - Verification

    func startVerify(peerID: String) async {
        guard let info = sessions[peerID], info.trust != .refused else { return }
        guard SafetyCode.isAvailable else {
            ui?.showError("Safety codes unavailable in this build")
            return
        }
        guard info.has(.verify) else {
            ui?.showError("\(info.name.isEmpty ? "This Mac" : info.name) needs to update Iris")
            return
        }
        var verify = VerifySession(localPeerID: identity.peerID, remotePeerID: peerID,
                                   transcript: info.transcript, now: clock(), randomBytes: randomBytes)
        let commit = verify.start(now: clock())
        store(verify, for: peerID)
        await sendVerify(commit, toPeer: peerID)
    }

    private func receiveVerify(_ payload: SecurePayload, from info: SessionInfo) async {
        let peerID = info.peerID
        let existing = verifySessions[peerID]
        var verify = existing ?? VerifySession(localPeerID: identity.peerID, remotePeerID: peerID,
                                               transcript: info.transcript, now: clock(),
                                               randomBytes: randomBytes)
        if existing == nil, payload.kind != .verifyCommit { return }
        let wasActive = existing.map { !$0.state.isFinished && $0.state != .idle } ?? false
        let reply = verify.receive(payload, now: clock())
        store(verify, for: peerID)
        if payload.kind == .verifyCommit, !wasActive, !verify.isCommitter {
            ui?.verifyRequested(peerID: peerID)
        }
        if let reply { await sendVerify(reply, toPeer: peerID) }
    }

    /// Bypasses the pin check; only the three `verify*` kinds.
    private func sendVerify(_ payload: SecurePayload, toPeer peerID: String) async {
        guard payload.kind.isVerify, let info = sessions[peerID], info.trust != .refused else { return }
        _ = await transport.send(payload, toPeer: peerID)
    }

    func verifyTick() {
        let now = clock()
        for (peerID, var verify) in verifySessions where !verify.state.isFinished {
            verify.tick(now: now)
            store(verify, for: peerID)
        }
    }

    private func store(_ verify: VerifySession, for peerID: String) {
        verifySessions[peerID] = verify
        verifications[peerID] = verify.state
        codes[peerID] = verify.code
    }

    func cancelVerify(peerID: String) {
        verifySessions[peerID] = nil
        verifications[peerID] = nil
        codes[peerID] = nil
    }

    func markVerified(peerID: String) {
        guard let info = sessions[peerID], info.trust == .pinned,
              let contact = fetchContact(info.deviceID) else { return }
        contact.trust = .verified
        save()
    }

    /// After a matching `/verify`: pin the pending key and trust it.
    func acceptPendingKey(deviceID: String) {
        guard let contact = fetchContact(deviceID), let pending = contact.pendingPublicKey else { return }
        contact.pin(pending)
        contact.trust = .verified
        contact.pendingPublicKey = nil
        contact.pendingSince = nil
        for (peerID, info) in sessions where info.deviceID == deviceID {
            sessions[peerID]?.trust = info.publicKey == pending
                ? (contact.isRequest ? .provisional : .pinned) : .quarantined
        }
        save()
        ui?.pendingKeyChanged(deviceID: deviceID)
        conversations?.reissueRosters(forMember: deviceID)
        scheduleFlush(deviceID)
    }

    /// Keep the old key: the new one is rejected and its sessions closed.
    func keepOldKey(deviceID: String) async {
        guard let contact = fetchContact(deviceID), let pending = contact.pendingPublicKey else { return }
        contact.reject(pending)
        contact.pendingPublicKey = nil
        contact.pendingSince = nil
        save()
        ui?.pendingKeyChanged(deviceID: deviceID)
        for (peerID, info) in sessions where info.deviceID == deviceID && info.publicKey == pending {
            sessions[peerID] = nil
            await transport.close(peerID: peerID)
        }
    }

    // MARK: - Receiving

    func receive(_ payload: SecurePayload, fromPeer peerID: String) async {
        guard let info = sessions[peerID] else { return }
        lastSeen[peerID] = clock()
        pulses[peerID, default: 0] += 1

        if payload.kind.isVerify {
            if info.trust != .refused { await receiveVerify(payload, from: info) }
            return
        }
        if payload.kind.isPlace {
            if info.trust != .refused { await places?.receive(payload, from: info) }
            return
        }
        if let roomID = payload.conversationID, let room = rooms?.rooms[roomID] {
            receiveRoomPayload(payload, in: room, from: info)
            return
        }
        if payload.kind == .roster, payload.roster?.isRoom == true {
            receiveRoomRoster(payload, from: info)
            return
        }
        switch info.trust {
        case .refused, .quarantined:
            return
        case .unknown:
            guard payload.kind == .message, payload.conversationID == nil else { return }
        case .provisional:
            guard payload.kind == .message else { return }
        case .pinned:
            break
        }

        switch payload.kind {
        case .message:
            await receiveMessage(payload, from: info)
        case .edit:
            if conversations?.receiveEdit(payload, from: info.deviceID) == true {
                await sendAck(payload.id, to: info)
            }
        case .ack:
            handleAck(payload, from: info)
        case .nudge:
            guard let conversationID = conversationID(for: payload, from: info) else { return }
            ui?.nudgeReceived(from: info.deviceID, in: conversationID)
        case .typing:
            guard let conversationID = conversationID(for: payload, from: info) else { return }
            ui?.typingChanged(deviceID: info.deviceID, in: conversationID, isTyping: payload.isTyping ?? false)
            if payload.conversationID == nil, payload.liveOn != nil || payload.liveDraft != nil {
                let draft = payload.liveDraft.map { String($0.prefix(PlaceRules.maxPostLength)) }
                ui?.liveChanged(deviceID: info.deviceID, in: conversationID, on: payload.liveOn, draft: draft)
            }
        case .roster, .leave:
            conversations?.receiveGroupControl(payload, from: info)
            await sendAck(payload.id, to: info)
        case .epochSync:
            peerEpochs[peerID] = payload.epochs ?? []
            applyEpochSync(payload.epochs ?? [], from: info)
        default:
            return
        }
    }

    /// The conversation a nudge or typing payload belongs to, if the
    /// sender may post there.
    private func conversationID(for payload: SecurePayload, from info: SessionInfo) -> UUID? {
        guard let group = payload.conversationID else {
            return Conversation.directID(identity.deviceID, info.deviceID)
        }
        return conversations?.isMember(info.deviceID, of: group) == true ? group : nil
    }

    private func receiveMessage(_ payload: SecurePayload, from info: SessionInfo) async {
        let conversationID = payload.conversationID ?? Conversation.directID(identity.deviceID, info.deviceID)
        // Duplicates: same (conversation, sender, id) → drop and re-ack;
        // the id under another sender or conversation → drop.
        if let existing = fetchMessages(id: payload.id).first {
            if existing.conversationID == conversationID, existing.senderID == info.deviceID {
                await sendAck(payload.id, to: info)
            }
            return
        }
        if payload.conversationID != nil {
            guard conversations?.isMember(info.deviceID, of: conversationID) == true else { return }
            if info.trust == .provisional {
                guard deliverableSession(for: info.deviceID, group: true)?.peerID == info.peerID else { return }
            }
        }
        guard conversations?.receive(payload, from: info.deviceID, session: info) == true else { return }
        if info.trust == .unknown, fetchContact(info.deviceID)?.isRequest == true {
            sessions[info.peerID]?.trust = .provisional
        }
        await sendAck(payload.id, to: info)
    }

    private func sendAck(_ id: UUID, to info: SessionInfo) async {
        guard info.has(.ack), info.trust != .refused, info.trust != .quarantined else { return }
        _ = await transport.send(SecurePayload(kind: .ack, id: id), toPeer: info.peerID)
    }

    private func handleAck(_ payload: SecurePayload, from info: SessionInfo) {
        let rows = fetchRows(Queries.outbox(messageID: payload.id, recipient: info.deviceID))
        guard !rows.isEmpty else { return }
        for row in rows where row.state.isOpen { row.state = .acked }
        save()
        recomputeStatus(messageID: payload.id)
    }

    // MARK: - Files (FileApprover)

    func decide(fileStart: SecurePayload, from peerID: String) async -> FileDecision {
        guard let info = sessions[peerID], info.trust == .pinned else { return .refuse }
        let id = fileStart.id
        let conversationID = fileStart.conversationID ?? Conversation.directID(identity.deviceID, info.deviceID)
        if let existing = fetchMessages(id: id).first {
            guard existing.conversationID == conversationID, existing.senderID == info.deviceID else {
                return .refuse
            }
            if existing.attachmentFile != nil { return .alreadyHave }
        }
        let maxBytes: Int
        if let group = fileStart.conversationID {
            guard conversations?.isMember(info.deviceID, of: group) == true else { return .refuse }
            maxBytes = FileTransferConfig.groupMaxFileBytes
        } else {
            maxBytes = FileTransferConfig.maxFileBytes
        }
        guard let size = fileStart.fileSize, size > 0, size <= maxBytes else { return .refuse }
        guard conversations?.beginIncomingFile(fileStart, from: info) == true else { return .refuse }
        return .accept(maxBytes: maxBytes)
    }

    // MARK: - Sending

    /// Queued, retried delivery (`message`, `roster`, `leave`, files).
    /// Returns `true` once the outbox rows are written.
    @discardableResult
    func send(_ payload: SecurePayload, to deviceID: String) async -> Bool {
        enqueue(payload, messageID: payload.id, conversationID: payload.conversationID, recipients: [deviceID])
        return true
    }

    /// One attempt over a current session; no dial, retry or queue.
    /// For `typing`, `nudge`, `ack` and `epochSync`.
    func sendLive(_ payload: SecurePayload, to deviceID: String) async {
        guard let info = deliverableSession(for: deviceID, group: payload.conversationID != nil) else { return }
        if let capability = Capability.required(for: payload, isRoomConversation: isRoom(payload.conversationID)),
           !info.has(capability) { return }
        _ = await transport.send(payload, toPeer: info.peerID)
    }

    /// Writes one row per recipient and tries to send each.
    @discardableResult
    func enqueue(_ payload: SecurePayload, messageID: UUID?, conversationID: UUID?,
                 recipients: [String], kind: OutboxKind? = nil) -> [OutboxItem] {
        guard let data = try? WireCoding.encoder().encode(payload) else { return [] }
        let rowKind = kind ?? Self.outboxKind(for: payload.kind)
        let rows = recipients.filter { $0 != identity.deviceID }.map { recipient in
            OutboxItem(messageID: messageID ?? payload.id, conversationID: conversationID,
                       recipientID: recipient, kind: rowKind, payload: data, now: clock())
        }
        for row in rows { context.insert(row) }
        save()
        for recipient in Set(rows.map(\.recipientID)) { scheduleFlush(recipient) }
        return rows
    }

    /// After an edit: open rows for the message carry the new text, so a
    /// recipient who hasn't had it yet gets the edited version.
    func rewriteOpenRows(messageID: UUID, text: String) {
        var changed = false
        for row in fetchRows(Queries.outbox(messageID: messageID)) where row.state.isOpen && row.kind == .message {
            guard var payload = row.decodedPayload, payload.kind == .message else { continue }
            payload.text = text
            guard let data = try? WireCoding.encoder().encode(payload) else { continue }
            row.payload = data
            changed = true
        }
        if changed { save() }
    }

    static func outboxKind(for kind: PayloadKind) -> OutboxKind {
        switch kind {
        case .roster: return .roster
        case .leave: return .leave
        case .fileStart: return .file
        default: return .message
        }
    }

    func enqueueFile(_ template: SecurePayload, messageID: UUID, conversationID: UUID?,
                     recipients: [String]) {
        enqueue(template, messageID: messageID, conversationID: conversationID,
                recipients: recipients, kind: .file)
    }

    /// Cancels this Mac's open rows to `deviceID` in a conversation.
    func cancelRows(to deviceID: String, in groupID: UUID) {
        let rows = fetchRows(Queries.outbox(recipient: deviceID, conversationID: groupID))
        var touched: Set<UUID> = []
        for row in rows where row.state.isOpen {
            row.state = .cancelled
            if let id = row.messageID { touched.insert(id) }
        }
        save()
        touched.forEach { recomputeStatus(messageID: $0) }
    }

    func cancelAllRows(in groupID: UUID) {
        let rows = fetchRows(Queries.outbox(conversationID: groupID))
        for row in rows where row.state.isOpen { row.state = .cancelled }
        save()
    }

    func deleteRows(to deviceID: String) {
        let rows = fetchRows(Queries.outbox(recipient: deviceID))
        for row in rows { context.delete(row) }
        save()
    }

    func scheduleFlush(_ deviceID: String) {
        Task { await self.flush(deviceID: deviceID) }
    }

    /// Sends a recipient's open rows in `createdAt` order.
    func flush(deviceID: String) async {
        guard !flushing.contains(deviceID) else {
            reflush.insert(deviceID)
            return
        }
        flushing.insert(deviceID)
        defer { flushing.remove(deviceID) }
        repeat {
            reflush.remove(deviceID)
            let ids = openRows(for: deviceID).map(\.id)
            for id in ids { await trySend(rowID: id) }
        } while reflush.contains(deviceID)
    }

    private func openRows(for deviceID: String) -> [OutboxItem] {
        let rows = fetchRows(Queries.outbox(recipient: deviceID))
        return rows.filter { $0.state.isOpen }
    }

    private func trySend(rowID: UUID) async {
        guard let row = fetchRow(rowID), row.state.isOpen else { return }
        guard let payload = row.decodedPayload else {
            row.state = .cancelled
            save()
            return
        }
        let messageID = row.messageID
        if clock().timeIntervalSince(row.createdAt) > Self.outboxLifetime {
            row.state = .expired
            save()
            recomputeStatus(messageID: messageID)
            return
        }
        let groupID = row.conversationID.flatMap { conversations?.isGroup($0) == true ? $0 : nil }
        if let groupID {
            if pausedGroups.contains(groupID) {
                row.state = .blocked
                save()
                recomputeStatus(messageID: messageID)
                return
            }
            let isControl = row.kind == .roster || row.kind == .leave
            if !isControl, conversations?.isMember(row.recipientID, of: groupID) != true {
                row.state = .cancelled
                save()
                recomputeStatus(messageID: messageID)
                return
            }
        }
        guard let info = deliverableSession(for: row.recipientID, group: groupID != nil) else {
            if row.state == .blocked || row.state == .needsUpdate { row.state = .waiting; save() }
            return
        }
        if let capability = Capability.required(for: payload, isRoomConversation: isRoom(payload.conversationID)),
           !info.has(capability) {
            row.state = .needsUpdate
            save()
            recomputeStatus(messageID: messageID)
            return
        }
        let sessionToken = "\(info.peerID)#\(sessionGeneration[info.peerID] ?? 0)"
        if row.state == .sent, sentOnSession[rowID] == sessionToken { return }
        if row.state == .needsUpdate || row.state == .blocked { row.state = .waiting }
        row.attempts += 1
        save()

        if row.kind == .file {
            guard let messageID, let message = fetchMessages(id: messageID).first,
                  message.senderID == identity.deviceID,
                  let file = message.attachmentFile else {
                row.state = .cancelled
                save()
                return
            }
            let result = await transport.sendFile(at: attachments.url(for: file), id: payload.id,
                                                  name: message.attachmentName ?? file,
                                                  toPeer: info.peerID, payloadTemplate: payload)
            guard let live = fetchRow(rowID), live.state.isOpen else { return }
            switch result {
            case .delivered, .alreadyHad:
                live.state = .acked
            case .refused:
                live.state = .cancelled
                conversations?.setStatus(.refused, for: messageID)
                save()
                return
            case .failed:
                break
            }
        } else {
            let ok = await transport.send(payload, toPeer: info.peerID)
            guard let live = fetchRow(rowID), live.state.isOpen else { return }
            if ok {
                live.state = .sent
                sentOnSession[rowID] = sessionToken
            }
        }
        save()
        recomputeStatus(messageID: messageID)
    }

    /// Technical Plan §5: a message's status from its rows.
    func recomputeStatus(messageID: UUID?) {
        guard let messageID, let message = fetchMessages(id: messageID).first,
              message.senderID == identity.deviceID else { return }
        let rows = fetchRows(Queries.outbox(messageID: messageID))
        guard !rows.isEmpty else { return }
        let live = rows.filter { $0.state != .cancelled }
        let status: MessageStatus
        if live.isEmpty {
            status = message.status == .refused ? .refused : .failed
        } else if live.allSatisfy({ $0.state == .acked }) {
            status = .delivered
        } else if live.allSatisfy({ $0.state == .acked || $0.state == .expired }) {
            status = live.contains { $0.state == .acked } ? .delivered : .failed
        } else if live.contains(where: { $0.state == .sent || $0.state == .acked }) {
            status = .sent
        } else {
            status = .queued
        }
        if message.status != status {
            conversations?.setStatus(status, for: messageID)
        }
    }

    func deliverySummary(for messageID: UUID) -> DeliverySummary {
        let rows = fetchRows(Queries.outbox(messageID: messageID))
        var summary = DeliverySummary()
        for row in rows where row.state != .cancelled {
            summary.total += 1
            if row.state == .acked { summary.acked += 1 }
            if row.state == .needsUpdate {
                summary.needsUpdate.append(fetchContact(row.recipientID)?.displayName ?? "Unnamed Mac")
            }
            if row.state == .blocked { summary.blocked = true }
        }
        return summary
    }

    // MARK: - epochSync (Technical Plan §7)

    func syncAndFlush(peerID: String) async {
        guard let info = sessions[peerID] else { return }
        if info.has(.groups), let groups = conversations?.groupsForEpochSync(with: info.deviceID), !groups.isEmpty {
            peerEpochs[peerID] = nil
            let mine = groups.map { EpochEntry(conversationID: $0.id, epoch: $0.epoch) }
            _ = await transport.send(SecurePayload(kind: .epochSync, epochs: mine), toPeer: peerID)
            let timeout = epochSyncTimeout
            await waitUntil(timeout: timeout) { self.peerEpochs[peerID] != nil || self.sessions[peerID] == nil }
        }
        await flush(deviceID: info.deviceID)
    }

    private func applyEpochSync(_ entries: [EpochEntry], from info: SessionInfo) {
        for entry in entries {
            guard let conversation = conversations?.conversation(entry.conversationID),
                  conversation.isGroup, !conversation.removedSelf else { continue }
            if entry.epoch > conversation.epoch {
                pause(conversation.id)
            } else if conversation.adminID == info.deviceID {
                // The admin confirms the epoch this Mac holds is current.
                resume(conversation.id)
            }
        }
    }

    private func pause(_ groupID: UUID) {
        pausedGroups.insert(groupID)
        let rows = fetchRows(Queries.outbox(conversationID: groupID))
        for row in rows where row.state == .waiting || row.state == .sent || row.state == .needsUpdate {
            if row.kind == .message || row.kind == .file { row.state = .blocked }
        }
        save()
    }

    private func resume(_ groupID: UUID) {
        guard pausedGroups.remove(groupID) != nil else { return }
        let rows = fetchRows(Queries.outbox(conversationID: groupID))
        var recipients: Set<String> = []
        for row in rows where row.state == .blocked {
            row.state = .waiting
            recipients.insert(row.recipientID)
        }
        save()
        for recipient in recipients { scheduleFlush(recipient) }
    }

    /// Called by `ConversationService` after it applied the admin's roster.
    func groupRosterApplied(_ groupID: UUID) {
        resume(groupID)
    }

    private func resetBlockedRows() {
        let rows = fetchRows(Queries.outbox(state: .blocked))
        for row in rows { row.state = .waiting }
        save()
    }

    // MARK: - Rooms (Technical Plan §9)

    func isRoom(_ conversationID: UUID?) -> Bool {
        guard let conversationID else { return false }
        return rooms?.rooms[conversationID] != nil
    }

    /// Room payloads are checked against the room-scoped pin (the roster
    /// key), not the contact pin. Nothing is acked or saved.
    private func receiveRoomPayload(_ payload: SecurePayload, in room: Room, from info: SessionInfo) {
        guard info.trust != .refused,
              let member = room.member(info.deviceID), member.publicKey == info.publicKey else { return }
        switch payload.kind {
        case .message:
            guard let text = payload.text, !text.isEmpty else { return }
            rooms?.append(text: text, from: info.deviceID, id: payload.id, lamport: payload.lamport,
                          to: room.id, now: clock())
        case .roomEnd:
            if info.deviceID == room.creatorID { rooms?.end(room.id) }
        case .roster:
            guard info.deviceID == room.creatorID, let roster = payload.roster, roster.isRoom,
                  roster.members.contains(where: { $0.deviceID == identity.deviceID }) else { return }
            rooms?.updateMembers(roster.members, title: roster.title, in: room.id)
        default:
            return
        }
    }

    /// A new room's roster: only from a non-request contact who names
    /// itself as admin and includes this Mac. Never creates contacts.
    private func receiveRoomRoster(_ payload: SecurePayload, from info: SessionInfo) {
        guard info.trust == .pinned, let roster = payload.roster, let roomID = payload.conversationID,
              roster.adminID == info.deviceID,
              roster.members.count <= RosterReducer.maxMembers,
              roster.members.contains(where: { $0.deviceID == identity.deviceID }),
              roster.members.first(where: { $0.deviceID == info.deviceID })?.publicKey == info.publicKey,
              conversations?.conversation(roomID) == nil else { return }
        let endsAt = roster.durationSeconds.map { clock().addingTimeInterval(TimeInterval($0)) }
        rooms?.insert(Room(id: roomID, creatorID: info.deviceID, title: roster.title,
                           members: roster.members, endsAt: endsAt))
    }

    /// Sends a room payload live to one member over a session whose key
    /// equals the member's roster key. Dials if the member is visible.
    @discardableResult
    func sendRoom(_ payload: SecurePayload, to member: RosterMember) async -> Bool {
        guard member.deviceID != identity.deviceID else { return true }
        if let info = sessions.values.first(where: {
            $0.deviceID == member.deviceID && $0.publicKey == member.publicKey && $0.trust != .refused
        }) {
            guard info.has(.rooms) else { return false }
            return await transport.send(payload, toPeer: info.peerID)
        }
        let peerID = Identity.fingerprint(member.publicKey)
        if presence.contains(where: { $0.peerID == peerID }) {
            await transport.dial(peerID: peerID)
        }
        return false
    }

    /// Whether a live session proves the room creator's roster key.
    func isConnected(to member: RosterMember) -> Bool {
        sessions.values.contains { $0.deviceID == member.deviceID && $0.publicKey == member.publicKey }
    }

    /// Every second: end rooms past their time or whose creator has been
    /// gone 30 s.
    func roomTick() {
        rooms?.tick(now: clock(), localDeviceID: identity.deviceID) { room in
            guard let creator = room.member(room.creatorID) else { return false }
            return self.isConnected(to: creator)
        }
    }

    // MARK: - Timers

    /// Every 30 s: dial contacts with waiting rows (Bonjour or last address).
    func reconnectTick() async {
        let rows = fetchRows(Queries.outbox(state: .waiting, or: .sent))
        for deviceID in Set(rows.map(\.recipientID)) {
            if deliverableSession(for: deviceID, group: true) != nil {
                await flush(deviceID: deviceID)
                continue
            }
            guard let contact = fetchContact(deviceID) else { continue }
            if presence.contains(where: { $0.peerID == contact.peerID }) {
                await transport.dial(peerID: contact.peerID)
            } else if let host = contact.lastKnownAddress {
                await transport.connect(toHost: host, port: defaultPort)
            }
        }
    }

    /// Rows older than 7 days become `expired`.
    func expireRows() {
        let cutoff = clock().addingTimeInterval(-Self.outboxLifetime)
        let rows = fetchRows(Queries.outbox(createdBefore: cutoff))
        var touched: Set<UUID> = []
        for row in rows where row.state.isOpen {
            row.state = .expired
            if let id = row.messageID { touched.insert(id) }
        }
        save()
        touched.forEach { recomputeStatus(messageID: $0) }
    }

    // MARK: - Helpers

    private func waitUntil(timeout: TimeInterval? = nil, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout ?? dialTimeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    func fetchContact(_ deviceID: String) -> Contact? {
        (try? context.fetch(Queries.contact(deviceID)))?.first
    }

    private func fetchMessages(id: UUID) -> [Message] {
        (try? context.fetch(Queries.messages(id: id))) ?? []
    }

    private func fetchRow(_ id: UUID) -> OutboxItem? {
        (try? context.fetch(Queries.outbox(id: id)))?.first
    }

    private func fetchRows(_ descriptor: FetchDescriptor<OutboxItem>) -> [OutboxItem] {
        (try? context.fetch(descriptor)) ?? []
    }

    private func save() {
        try? context.save()
    }
}
