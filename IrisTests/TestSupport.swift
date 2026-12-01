import Foundation
import CryptoKit
import SwiftData
import XCTest

/// A settable clock shared by router and service.
final class TestClock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_700_000_000)
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

/// Records every `UIEventSink` call.
@MainActor
final class RecordingUI: UIEventSink {
    var presence: [[PeerPresence]] = []
    var incoming: [(UUID, Bool)] = []
    var nudges: [String] = []
    var typing: [(String, Bool)] = []
    var pendingKeys: [String] = []
    var verifyRequests: [String] = []
    var progress: [(UUID, Double)] = []
    var errors: [String] = []

    func presenceChanged(_ peers: [PeerPresence]) { presence.append(peers) }
    func incomingMessage(in conversationID: UUID, isRequest: Bool) { incoming.append((conversationID, isRequest)) }
    func nudgeReceived(from deviceID: String, in conversationID: UUID) { nudges.append(deviceID) }
    func typingChanged(deviceID: String, in conversationID: UUID, isTyping: Bool) { typing.append((deviceID, isTyping)) }
    var live: [(String, Bool?, String?)] = []
    func liveChanged(deviceID: String, in conversationID: UUID, on: Bool?, draft: String?) {
        live.append((deviceID, on, draft))
    }
    func pendingKeyChanged(deviceID: String) { pendingKeys.append(deviceID) }
    func verifyRequested(peerID: String) { verifyRequests.append(peerID) }
    func fileProgress(messageID: UUID, fraction: Double) { progress.append((messageID, fraction)) }
    func showError(_ text: String) { errors.append(text) }
}

/// A scriptable transport. Records what the router sends.
@MainActor
final class FakeTransport: SessionTransport {
    nonisolated let events: AsyncStream<NetworkEvent>
    nonisolated let continuation: AsyncStream<NetworkEvent>.Continuation

    var sent: [(peerID: String, payload: SecurePayload)] = []
    var files: [(peerID: String, id: UUID)] = []
    var dialed: [String] = []
    var connectedHosts: [String] = []
    var closed: [String] = []
    var livePeers: Set<String> = []
    var fileResult: FileSendResult = .delivered
    var approver: FileApprover?
    /// Called on `dial` / `connect`, e.g. to emit `sessionOpened`.
    var onDial: (@MainActor (String) -> Void)?
    var onConnect: (@MainActor (String) -> Void)?

    init() {
        (events, continuation) = AsyncStream.makeStream(of: NetworkEvent.self)
    }

    func send(_ payload: SecurePayload, toPeer peerID: String) async -> Bool {
        guard livePeers.contains(peerID) else { return false }
        sent.append((peerID, payload))
        return true
    }

    func caps(of peerID: String) async -> [String]? { nil }

    func dial(peerID: String) async {
        dialed.append(peerID)
        onDial?(peerID)
    }

    func connect(toHost host: String, port: UInt16) async {
        connectedHosts.append(host)
        onConnect?(host)
    }

    func sendFile(at url: URL, id: UUID, name: String, toPeer peerID: String,
                  payloadTemplate: SecurePayload) async -> FileSendResult {
        guard livePeers.contains(peerID) else { return .failed }
        files.append((peerID, id))
        return fileResult
    }

    func close(peerID: String) async {
        closed.append(peerID)
        livePeers.remove(peerID)
    }

    func setFileApprover(_ approver: FileApprover) async {
        self.approver = approver
    }

    var advertisedPlaces: [PlaceAdvert?] = []

    func advertisePlace(_ place: PlaceAdvert?) async {
        advertisedPlaces.append(place)
    }

    func sentKinds(to peerID: String? = nil) -> [PayloadKind] {
        sent.filter { peerID == nil || $0.peerID == peerID }.map(\.payload.kind)
    }
}

/// A remote Mac as the router sees it.
struct TestPeer {
    let identity: Identity
    var caps: [String] = Capability.advertisedRaw
    var transcript = Data(repeating: 7, count: 32)

    init(deviceID: String, name: String = "Peer", key: Curve25519.KeyAgreement.PrivateKey = .init()) {
        identity = Identity(privateKey: key, deviceID: deviceID, displayName: name)
    }

    var peerID: String { identity.peerID }
    var deviceID: String { identity.deviceID }
    var publicKey: Data { identity.publicKey }

    /// Same device, new key (reinstall or impostor).
    func rekeyed() -> TestPeer {
        var peer = TestPeer(deviceID: deviceID, name: identity.displayName)
        peer.caps = caps
        return peer
    }

    func opened(address: String? = nil) -> NetworkEvent {
        .sessionOpened(peerID: peerID, deviceID: deviceID, name: identity.displayName,
                       publicKey: publicKey, caps: caps, address: address, transcript: transcript)
    }
}

/// One Mac: in-memory store, router, conversation service and a fake transport.
@MainActor
final class Harness {
    let container: ModelContainer
    let context: ModelContext
    let identity: Identity
    let transport = FakeTransport()
    let router: MessageRouter
    let service: ConversationService
    let ui = RecordingUI()
    let clock = TestClock()
    let paths: AppPaths
    let rooms = RoomStore()
    let places: PlaceEngine

    init(deviceID: String = "local-device", name: String = "Local Mac") throws {
        container = try StoreSetup.inMemoryContainer()
        context = container.mainContext
        identity = Identity(privateKey: .init(), deviceID: deviceID, displayName: name)
        paths = AppPaths(base: FileManager.default.temporaryDirectory
            .appendingPathComponent("IrisTests-\(UUID().uuidString)", isDirectory: true))
        let attachments = AttachmentStore(paths: paths)
        let clock = self.clock
        router = MessageRouter(transport: transport, context: context, identity: identity,
                               attachments: attachments, clock: { clock.now })
        router.dialTimeout = 0.3
        router.epochSyncTimeout = 0.2
        router.randomBytes = { count in Data((0..<count).map { _ in UInt8.random(in: 0...255) }) }
        service = ConversationService(context: context, identity: identity, router: router,
                                      attachments: attachments, ui: ui)
        service.clock = { clock.now }
        router.conversations = service
        router.ui = ui
        router.rooms = rooms
        service.rooms = rooms
        places = PlaceEngine(router: router, archive: PlaceArchive(paths: paths), clock: { clock.now })
        router.places = places
    }

    var attachments: AttachmentStore { AttachmentStore(paths: paths) }

    func cleanUp() {
        try? FileManager.default.removeItem(at: paths.base)
    }

    /// Lets scheduled flush tasks run.
    func settle() async {
        for _ in 0..<40 { await Task.yield() }
    }

    /// Waits out an `epochSync` exchange (timeout 0.2 s) and the flush after it.
    func waitForFlush() async {
        try? await Task.sleep(for: .milliseconds(350))
        await settle()
    }

    func open(_ peer: TestPeer, address: String? = nil) async {
        transport.livePeers.insert(peer.peerID)
        await router.handle(peer.opened(address: address))
        await settle()
    }

    func close(_ peer: TestPeer) async {
        transport.livePeers.remove(peer.peerID)
        await router.handle(.sessionClosed(peerID: peer.peerID))
    }

    func deliver(_ payload: SecurePayload, from peer: TestPeer) async {
        await router.handle(.payload(peerID: peer.peerID, payload))
        await settle()
    }

    /// Opens a session and pins it via the Nearby action.
    @discardableResult
    func befriend(_ peer: TestPeer) async -> UUID? {
        await open(peer)
        let id = await router.openChat(withPeer: peer.peerID)
        await settle()
        return id
    }

    func contact(_ deviceID: String) -> Contact? { service.contact(deviceID) }

    func messages(in conversationID: UUID) -> [Message] { service.messages(in: conversationID) }

    func rows() -> [OutboxItem] {
        (try? context.fetch(Queries.allOutbox())) ?? []
    }

    func message(_ id: UUID) -> Message? { service.message(id) }

    func directID(_ peer: TestPeer) -> UUID { Conversation.directID(identity.deviceID, peer.deviceID) }

    static func text(_ text: String, id: UUID = UUID(), conversationID: UUID? = nil, lamport: Int? = nil) -> SecurePayload {
        SecurePayload(kind: .message, id: id, text: text, conversationID: conversationID, lamport: lamport)
    }
}

extension Data {
    static func random(_ count: Int) -> Data {
        Data((0..<count).map { _ in UInt8.random(in: 0...255) })
    }
}
