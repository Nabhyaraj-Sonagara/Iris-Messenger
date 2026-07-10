import Foundation
import SwiftData
import Observation
import AppKit

/// The single view model behind the whole UI (MVVM).
///
/// Responsibilities:
///  - subscribe to `NetworkManager` events (which arrive on the main queue)
///    and translate them into SwiftData mutations + observable UI state,
///  - expose user intents (send, nudge, rename, add-by-MAC) that hop back
///    into the network layer,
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

    /// MACs whose current handshake key does not match the pinned key.
    private(set) var trustWarnings: Set<String> = []

    /// Sidebar selection (a peer MAC).
    var selectedMAC: String?

    let localMAC: String
    let localName: String

    // MARK: Private

    private let network: NetworkManager
    private let context: ModelContext
    private var nudgeClearTask: Task<Void, Never>?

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

        let messageID = message.id
        network.sendMessage(trimmed,
                            isWhisper: whisper,
                            id: messageID,
                            to: mac,
                            hostHint: contact.lastKnownAddress) { [weak self] delivered in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Re-fetch by ID rather than touching the captured model:
                // the user may have deleted the contact (cascade-deleting
                // this message) while the send was still in flight.
                let descriptor = FetchDescriptor<Message>(
                    predicate: #Predicate { $0.id == messageID })
                guard let live = (try? self.context.fetch(descriptor))?.first else { return }
                live.status = delivered ? .sent : .failed
                try? self.context.save()
            }
        }
    }

    func sendNudge(to mac: String) {
        let hostHint = fetchContact(mac: mac)?.lastKnownAddress
        network.sendNudge(to: mac, hostHint: hostHint)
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
        if selectedMAC == contact.macAddress { selectedMAC = nil }
        context.delete(contact) // messages cascade
        try? context.save()
    }

    func displayName(for mac: String) -> String {
        if let contact = fetchContact(mac: mac) { return contact.displayName }
        if let name = presence[mac]?.name { return name }
        return "Device \(mac)"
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

    // MARK: - Contact persistence helpers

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
