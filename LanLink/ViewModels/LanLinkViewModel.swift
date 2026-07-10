import Foundation
import SwiftData
import Observation
import AppKit
import UniformTypeIdentifiers

/// The single view model behind the whole UI (MVVM).
///
/// Responsibilities:
///  - subscribe to `NetworkManager` events (which arrive on the main queue)
///    and translate them into SwiftData mutations + observable UI state,
///  - expose user intents (send, attach files, nudge, rename, add-by-MAC)
///    that hop back into the network layer,
///  - enforce the contact rule: a device is permanently saved to the
///    sidebar the moment the user first messages it,
///  - TOFU key pinning and trust warnings.
///
/// Everything here is MainActor-isolated; the heavy lifting stays on the
/// network queue inside `NetworkManager`.
@MainActor
@Observable
final class LanLinkViewModel {

    // MARK: Observable UI state

    /// Live presence keyed by MAC. Missing key ⇒ offline.
    private(set) var presence: [String: PeerPresence] = [:]

    /// Incremented for every received nudge — the menu bar icon's bounce
    /// symbol effect is keyed on this value.
    private(set) var nudgePulse = 0

    /// Transient banner text ("👋 John's MacBook nudged you"), auto-cleared.
    private(set) var activeNudge: String?

    /// Transient failure banner ("Couldn't read that file"), auto-cleared.
    private(set) var errorBanner: String?

    /// MACs whose current handshake key does not match the pinned key.
    private(set) var trustWarnings: Set<String> = []

    /// Live attachment transfer progress (0…1) keyed by message ID —
    /// covers outgoing sends and incoming receives alike.
    private(set) var transferProgress: [UUID: Double] = [:]

    /// Peers whose keyboard is currently active in our chat.
    private(set) var typingPeers: Set<String> = []

    /// Messages that arrived while their chat wasn't front-most, per MAC.
    private(set) var unreadCounts: [String: Int] = [:]

    /// Sidebar selection (a peer MAC). Selecting a chat marks it read.
    var selectedMAC: String? {
        didSet {
            if let mac = selectedMAC { unreadCounts[mac] = nil }
        }
    }

    let localMAC: String
    let localName: String

    // MARK: Private

    private let network: NetworkManager
    private let context: ModelContext
    private var nudgeClearTask: Task<Void, Never>?
    private var errorClearTask: Task<Void, Never>?
    private var typingExpiry: [String: Task<Void, Never>] = [:]
    private var lastTypingSentAt: [String: Date] = [:]

    /// Latest handshake key per peer, kept even when no Contact row exists
    /// yet. When the first message creates the Contact, the key seen during
    /// the session that carried it is pinned immediately — otherwise the
    /// TOFU pin would only happen on some *later* handshake, leaving the
    /// very first conversation unpinned.
    private var latestPeerKeys: [String: Data] = [:]

    init(network: NetworkManager, context: ModelContext) {
        self.network = network
        self.context = context
        self.localMAC = network.identity.macAddress
        self.localName = network.identity.displayName

        wireNetworkCallbacks()
        network.start()

        // Returning to the app clears the selected chat's unread badge
        // (messages that arrived while another app was frontmost).
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let mac = self?.selectedMAC { self?.unreadCounts[mac] = nil }
            }
        }
    }

    // MARK: - Network event wiring

    /// NetworkManager guarantees these closures fire on the main queue;
    /// `MainActor.assumeIsolated` makes that contract explicit to the
    /// compiler without an extra async hop.
    private func wireNetworkCallbacks() {
        network.onPresenceChange = { [weak self] list in
            MainActor.assumeIsolated {
                self?.presence = Dictionary(uniqueKeysWithValues: list.map { ($0.mac, $0) })
            }
        }
        network.onMessage = { [weak self] mac, name, payload in
            MainActor.assumeIsolated { self?.receiveMessage(from: mac, name: name, payload: payload) }
        }
        network.onNudge = { [weak self] mac, name in
            MainActor.assumeIsolated { self?.receiveNudge(from: mac, name: name) }
        }
        network.onHandshake = { [weak self] mac, name, publicKey in
            MainActor.assumeIsolated { self?.handleHandshake(mac: mac, name: name, publicKey: publicKey) }
        }
        network.onFileStart = { [weak self] mac, name, payload in
            MainActor.assumeIsolated { self?.receiveFileStart(from: mac, name: name, payload: payload) }
        }
        network.onFileProgress = { [weak self] id, fraction in
            MainActor.assumeIsolated { self?.transferProgress[id] = fraction }
        }
        network.onFileComplete = { [weak self] mac, id, fileName, data in
            MainActor.assumeIsolated { self?.receiveFileComplete(from: mac, id: id, fileName: fileName, data: data) }
        }
        network.onFileFailed = { [weak self] id in
            MainActor.assumeIsolated { self?.fileTransferFailed(id) }
        }
        network.onTyping = { [weak self] mac, isTyping in
            MainActor.assumeIsolated { self?.receiveTyping(from: mac, isTyping: isTyping) }
        }
    }

    // MARK: - User intents

    func sendMessage(_ text: String, whisper: Bool, to mac: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // FEATURE RULE: sending a message permanently saves the device.
        let contact = upsertContact(mac: mac, name: presence[mac]?.name)

        let message = Message(peerMAC: mac,
                              text: trimmed,
                              isFromMe: true,
                              isWhisper: whisper,
                              status: .sending)
        message.contact = contact
        context.insert(message)
        try? context.save()

        // The message itself tells the peer we're done typing.
        lastTypingSentAt[mac] = nil

        let messageID = message.id
        network.sendMessage(trimmed,
                            isWhisper: whisper,
                            id: messageID,
                            to: mac,
                            hostHint: contact.lastKnownAddress) { [weak self] delivered in
            MainActor.assumeIsolated {
                self?.updateMessageStatus(id: messageID, to: delivered ? .sent : .failed)
            }
        }
    }

    /// Sends every dropped/picked file as its own attachment message.
    func sendFiles(_ urls: [URL], whisper: Bool, to mac: String) {
        for url in urls {
            Task { await sendFile(at: url, whisper: whisper, to: mac) }
        }
    }

    private enum FileReadError: Error { case isDirectory, tooLarge, unreadable }

    private func sendFile(at url: URL, whisper: Bool, to mac: String) async {
        let id = UUID()
        let name = url.lastPathComponent

        // Read + local copy off the main thread; a video can be tens of MB.
        // The copy keeps the sender's bubble rendering even after the
        // source file moves or the drag source disappears.
        let loaded: Result<(data: Data, storedFile: String), FileReadError> =
            await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }

                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if values?.isDirectory == true { return .failure(.isDirectory) }
                if let size = values?.fileSize, size > FileTransferConfig.maxFileBytes {
                    return .failure(.tooLarge)
                }
                guard let data = try? Data(contentsOf: url), !data.isEmpty,
                      data.count <= FileTransferConfig.maxFileBytes else {
                    return .failure(.unreadable)
                }
                guard let stored = try? AttachmentStore.store(data, preferredName: url.lastPathComponent, id: id) else {
                    return .failure(.unreadable)
                }
                return .success((data, stored))
            }.value

        let data: Data
        let storedFile: String
        switch loaded {
        case .success(let result):
            (data, storedFile) = result
        case .failure(.isDirectory):
            showError("Folders can't be sent — compress \"\(name)\" first.")
            return
        case .failure(.tooLarge):
            showError("\"\(name)\" is over the 100 MB limit.")
            return
        case .failure(.unreadable):
            showError("Couldn't read \"\(name)\".")
            return
        }

        let contact = upsertContact(mac: mac, name: presence[mac]?.name)
        let message = Message(id: id,
                              peerMAC: mac,
                              text: "",
                              isFromMe: true,
                              isWhisper: whisper,
                              status: .sending)
        message.attachmentName = name
        message.attachmentFile = storedFile
        message.attachmentSize = data.count
        message.contact = contact
        context.insert(message)
        try? context.save()
        transferProgress[id] = 0

        network.sendFile(data,
                         named: name,
                         isWhisper: whisper,
                         id: id,
                         to: mac,
                         hostHint: contact.lastKnownAddress) { [weak self] delivered in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.transferProgress[id] = nil
                self.updateMessageStatus(id: id, to: delivered ? .sent : .failed)
            }
        }
    }

    func sendNudge(to mac: String) {
        let hostHint = fetchContact(mac: mac)?.lastKnownAddress
        network.sendNudge(to: mac, hostHint: hostHint)
    }

    /// Called on every draft keystroke; relays "typing" to the peer at most
    /// every 2.5 s (the receiver expires it after 4 s of silence) and
    /// "stopped" the moment the draft empties.
    func draftChanged(_ draft: String, for mac: String) {
        if draft.isEmpty {
            if lastTypingSentAt[mac] != nil {
                lastTypingSentAt[mac] = nil
                network.sendTyping(false, to: mac)
            }
            return
        }
        let now = Date()
        if let last = lastTypingSentAt[mac], now.timeIntervalSince(last) < 2.5 { return }
        lastTypingSentAt[mac] = now
        network.sendTyping(true, to: mac)
    }

    /// Manual-connection path for networks that filter mDNS.
    func addManualDevice(mac rawMAC: String, host: String, alias: String) {
        let mac = MACAddress.normalize(rawMAC)
        guard MACAddress.isValid(mac) else { return }
        let contact = upsertContact(mac: mac, name: nil)
        if !alias.trimmingCharacters(in: .whitespaces).isEmpty {
            contact.alias = alias
        }
        let trimmedHost = host.trimmingCharacters(in: .whitespaces)
        if !trimmedHost.isEmpty {
            contact.lastKnownAddress = trimmedHost
            network.connect(toHost: trimmedHost, expectedMAC: mac)
        }
        try? context.save()
        selectedMAC = mac
    }

    func rename(_ contact: Contact, to alias: String) {
        let trimmed = alias.trimmingCharacters(in: .whitespaces)
        contact.alias = trimmed.isEmpty ? nil : trimmed
        try? context.save()
    }

    func delete(_ contact: Contact) {
        // Attachment files live outside SwiftData — reap them with the rows.
        for message in contact.messages {
            if let file = message.attachmentFile {
                try? FileManager.default.removeItem(at: AttachmentStore.url(for: file))
            }
        }
        if selectedMAC == contact.macAddress { selectedMAC = nil }
        context.delete(contact) // messages cascade
        try? context.save()
    }

    func displayName(for mac: String) -> String {
        if let contact = fetchContact(mac: mac) { return contact.displayName }
        if let name = presence[mac]?.name { return name }
        return "Device \(mac)"
    }

    // MARK: - Attachment actions

    func openAttachment(_ message: Message) {
        guard let url = message.attachmentURL,
              FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.open(url)
    }

    func revealAttachment(_ message: Message) {
        guard let url = message.attachmentURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func saveAttachment(_ message: Message) {
        guard let source = message.attachmentURL else { return }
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
        guard let url = message.attachmentURL,
              let image = NSImage(contentsOf: url) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }

    // MARK: - Incoming events

    private func receiveMessage(from mac: String, name: String?, payload: SecurePayload) {
        let contact = upsertContact(mac: mac, name: name)
        contact.lastSeenAt = Date()

        let message = Message(id: payload.id,
                              peerMAC: mac,
                              text: payload.text ?? "",
                              isFromMe: false,
                              isWhisper: payload.isWhisper,
                              timestamp: Date(), // local clock; peers' clocks may skew
                              status: .sent)
        message.contact = contact
        context.insert(message)
        try? context.save()

        // A real message supersedes the typing indicator instantly.
        typingExpiry[mac]?.cancel()
        typingPeers.remove(mac)

        registerIncoming(from: mac)
    }

    /// An incoming transfer announced itself: create the bubble immediately
    /// so the receiver watches the file arrive with live progress.
    private func receiveFileStart(from mac: String, name: String?, payload: SecurePayload) {
        guard let rawName = payload.fileName else { return }
        let contact = upsertContact(mac: mac, name: name)
        contact.lastSeenAt = Date()

        // Redelivery of a transfer we already have (sender retry) — ignore.
        guard fetchMessage(id: payload.id) == nil else { return }

        let message = Message(id: payload.id,
                              peerMAC: mac,
                              text: "",
                              isFromMe: false,
                              isWhisper: payload.isWhisper,
                              timestamp: Date(),
                              status: .sending)
        message.attachmentName = AttachmentStore.sanitized(rawName)
        message.attachmentSize = payload.fileSize
        message.contact = contact
        context.insert(message)
        try? context.save()
        transferProgress[payload.id] = 0
    }

    private func receiveFileComplete(from mac: String, id: UUID, fileName: String, data: Data) {
        Task { [weak self] in
            // Disk write off the main thread; the file can be 100 MB.
            let stored = await Task.detached(priority: .userInitiated) {
                try? AttachmentStore.store(data, preferredName: fileName, id: id)
            }.value

            guard let self else { return }
            self.transferProgress[id] = nil
            guard let stored else {
                self.updateMessageStatus(id: id, to: .failed)
                return
            }
            if let message = self.fetchMessage(id: id) {
                message.attachmentFile = stored
                message.status = .sent
                try? self.context.save()
            }
            self.registerIncoming(from: mac)
        }
    }

    private func fileTransferFailed(_ id: UUID) {
        transferProgress[id] = nil
        updateMessageStatus(id: id, to: .failed)
    }

    private func receiveTyping(from mac: String, isTyping: Bool) {
        typingExpiry[mac]?.cancel()
        if isTyping {
            typingPeers.insert(mac)
            typingExpiry[mac] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                self?.typingPeers.remove(mac)
            }
        } else {
            typingPeers.remove(mac)
        }
    }

    /// Unread badge + a soft pop for chats that aren't front-most.
    private func registerIncoming(from mac: String) {
        guard mac != selectedMAC || !NSApp.isActive else { return }
        unreadCounts[mac, default: 0] += 1
        NSSound(named: "Pop")?.play()
    }

    /// The "Nudge" receiver side:
    ///  - bounce the Dock icon (`requestUserAttention`),
    ///  - bounce the menu bar icon (symbol effect keyed on `nudgePulse`),
    ///  - play a short marimba-like system tap,
    ///  - flash a transient banner.
    private func receiveNudge(from mac: String, name: String?) {
        nudgePulse += 1
        NSSound(named: "Tink")?.play()
        NSApp.requestUserAttention(.criticalRequest)

        let display = fetchContact(mac: mac)?.displayName ?? name ?? "Device \(mac)"
        activeNudge = "👋 \(display) nudged you"
        nudgeClearTask?.cancel()
        nudgeClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.activeNudge = nil
        }
    }

    /// TOFU key pinning. Contacts are only *updated* here — a device is not
    /// auto-saved just because it appeared on the network.
    private func handleHandshake(mac: String, name: String?, publicKey: Data) {
        latestPeerKeys[mac] = publicKey // remembered for pin-on-create
        guard let contact = fetchContact(mac: mac) else { return }
        if let name, !name.isEmpty { contact.deviceName = name }
        contact.lastSeenAt = Date()

        if let pinned = contact.pinnedPublicKey {
            if pinned == publicKey {
                trustWarnings.remove(mac)
            } else {
                // Different key than first contact ⇒ possible impersonation.
                trustWarnings.insert(mac)
            }
        } else {
            contact.pinnedPublicKey = publicKey // first contact: pin it
        }
        try? context.save()
    }

    // MARK: - Helpers

    private func showError(_ text: String) {
        errorBanner = text
        errorClearTask?.cancel()
        errorClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.errorBanner = nil
        }
    }

    /// Re-fetch by ID rather than holding a model reference across async
    /// gaps: the user may have deleted the contact (cascade-deleting the
    /// message) while a send/transfer was still in flight.
    private func updateMessageStatus(id: UUID, to status: Message.DeliveryStatus) {
        guard let live = fetchMessage(id: id) else { return }
        live.status = status
        try? context.save()
    }

    private func fetchMessage(id: UUID) -> Message? {
        let descriptor = FetchDescriptor<Message>(predicate: #Predicate { $0.id == id })
        return (try? context.fetch(descriptor))?.first
    }

    private func fetchContact(mac: String) -> Contact? {
        let descriptor = FetchDescriptor<Contact>(predicate: #Predicate { $0.macAddress == mac })
        return (try? context.fetch(descriptor))?.first
    }

    private func upsertContact(mac: String, name: String?) -> Contact {
        if let existing = fetchContact(mac: mac) {
            if let name, !name.isEmpty { existing.deviceName = name }
            return existing
        }
        let contact = Contact(macAddress: mac, deviceName: name)
        contact.lastSeenAt = Date()
        contact.pinnedPublicKey = latestPeerKeys[mac] // TOFU pin on creation
        context.insert(contact)
        try? context.save()
        return contact
    }
}
