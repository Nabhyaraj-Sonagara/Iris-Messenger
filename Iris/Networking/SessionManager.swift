import Foundation
import Network

/// Transport only (Technical Plan §1): Bonjour discovery and advertising,
/// one encrypted `PeerConnection` per peer, the heartbeat, and file
/// streaming/assembly. Every dictionary is keyed by peer ID; it knows
/// nothing about contacts, pins or the outbox.
///
/// THREADING: every stored property is "queue only" — touched only on
/// `queue`. The `async` methods hop onto it with a continuation, so main
/// actor callers never block. That confinement is why the class is
/// `@unchecked Sendable`. `PeerConnection`, `FileStreamer` and
/// `FileAssembler` never leave the queue.
final class SessionManager: SessionTransport, @unchecked Sendable {

    private enum Config {
        static let serviceType = "_iris._tcp"
        static let heartbeatInterval: TimeInterval = 5
        static let staleInterval: TimeInterval = 15
    }

    let events: AsyncStream<NetworkEvent>
    private let continuation: AsyncStream<NetworkEvent>.Continuation

    private let identity: Identity
    private let attachments: AttachmentStore
    private let port: UInt16
    private let advertise: Bool
    private let browse: Bool
    private let queue = DispatchQueue(label: "com.iris.network", qos: .userInitiated)

    // Queue only.
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var heartbeatTimer: DispatchSourceTimer?
    private var established: [String: PeerConnection] = [:]
    private var pending: [PeerConnection] = []
    private var discovered: [String: DiscoveredPeer] = [:]
    private var latency: [String: TimeInterval] = [:]
    private var unreachableSince: [String: Date] = [:]
    private var streamers: [UUID: FileStreamer] = [:]
    private var assemblers: [UUID: FileAssembler] = [:]
    private var awaitingDecision: Set<UUID> = []
    private weak var approver: FileApprover?

    private struct DiscoveredPeer {
        var name: String?
        var endpoint: NWEndpoint
        var place: PlaceAdvert?
    }

    /// The Room this Mac hosts, in its TXT record. Queue only.
    private var advertisedPlace: PlaceAdvert?

    init(identity: Identity, attachments: AttachmentStore,
         port: UInt16 = 42424, advertise: Bool = true, browse: Bool = true) {
        self.identity = identity
        self.attachments = attachments
        self.port = port
        self.advertise = advertise
        self.browse = browse
        (events, continuation) = AsyncStream.makeStream(of: NetworkEvent.self)
    }

    // MARK: - Lifecycle

    enum StartError: Error { case listenerFailed }

    /// Returns once the listener is ready.
    func start() async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            let once = OnceFlag()
            queue.async {
                self.startListener { ok in
                    guard once.claim() else { return }
                    if ok { done.resume() } else { done.resume(throwing: StartError.listenerFailed) }
                }
                if self.browse { self.startBrowser() }
                self.startHeartbeat()
            }
        }
    }

    func stop() async {
        await onQueue {
            self.heartbeatTimer?.cancel()
            self.heartbeatTimer = nil
            self.browser?.cancel()
            self.listener?.cancel()
            for connection in self.pending + Array(self.established.values) {
                connection.delegate = nil
                connection.cancel()
            }
            self.pending = []
            self.established = [:]
            self.continuation.finish()
        }
    }

    var boundPort: UInt16 {
        get async { await onQueue { self.listener?.port?.rawValue ?? 0 } }
    }

    // MARK: - SessionTransport

    func send(_ payload: SecurePayload, toPeer peerID: String) async -> Bool {
        await onQueue { self.established[peerID]?.send(payload) ?? false }
    }

    func caps(of peerID: String) async -> [String]? {
        await onQueue { self.established[peerID]?.remoteCaps }
    }

    func dial(peerID: String) async {
        await onQueue {
            guard self.established[peerID] == nil, !self.hasPending(to: peerID),
                  let peer = self.discovered[peerID] else { return }
            self.dial(peer.endpoint, expectedPeerID: peerID, dialHost: nil)
        }
    }

    func connect(toHost host: String, port: UInt16) async {
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        await onQueue {
            self.dial(.hostPort(host: NWEndpoint.Host(trimmed), port: nwPort),
                      expectedPeerID: nil, dialHost: trimmed)
        }
    }

    func sendFile(at url: URL, id: UUID, name: String, toPeer peerID: String,
                  payloadTemplate: SecurePayload) async -> FileSendResult {
        await withCheckedContinuation { (done: CheckedContinuation<FileSendResult, Never>) in
            queue.async {
                guard let connection = self.established[peerID], self.streamers[id] == nil else {
                    done.resume(returning: .failed)
                    return
                }
                let streamer = FileStreamer(
                    id: id, peerID: peerID, url: url, name: name, template: payloadTemplate,
                    queue: self.queue,
                    sendPayload: { [weak connection] payload, processed in
                        guard let connection else { processed?(false); return false }
                        return connection.send(payload, whenProcessed: processed)
                    },
                    completion: { result in
                        // Runs once; finish() drops the closure, so this
                        // short-lived strong reference doesn't leak.
                        self.streamers[id] = nil
                        done.resume(returning: result)
                    })
                let events = self.continuation
                streamer.onProgress = { fraction in events.yield(.fileProgress(id: id, fraction: fraction)) }
                self.streamers[id] = streamer
                streamer.start()
            }
        }
    }

    func close(peerID: String) async {
        await onQueue { self.established[peerID]?.cancel() }
    }

    func setFileApprover(_ approver: FileApprover) async {
        await onQueue { self.approver = approver }
    }

    private func onQueue<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { (done: CheckedContinuation<T, Never>) in
            queue.async { done.resume(returning: body()) }
        }
    }

    // MARK: - Listener

    private func startListener(onReady: @escaping @Sendable (Bool) -> Void) {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        params.allowLocalEndpointReuse = true

        let listener: NWListener
        if port != 0, let fixed = NWEndpoint.Port(rawValue: port),
           let onFixed = try? NWListener(using: params, on: fixed) {
            listener = onFixed
        } else if let ephemeral = try? NWListener(using: params) {
            // Port taken (another instance?) or tests: ephemeral port.
            listener = ephemeral
        } else {
            onReady(false)
            return
        }

        if advertise {
            listener.service = service()
        }

        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            let peer = PeerConnection(connection: connection, direction: .inbound,
                                      identity: self.identity, queue: self.queue)
            peer.delegate = self
            self.pending.append(peer)
            peer.start()
        }
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                onReady(true)
            case .failed:
                onReady(false)
                guard let self else { return }
                self.queue.asyncAfter(deadline: .now() + 3) { self.startListener { _ in } }
            default:
                break
            }
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    /// The Bonjour service with this Mac's TXT record, Room included.
    private func service() -> NWListener.Service {
        var txt = ["id": identity.peerID,
                   "name": identity.displayName,
                   "proto": String(WireProtocol.protocolVersion)]
        if let place = advertisedPlace {
            txt.merge(place.txt) { _, new in new }
        }
        return NWListener.Service(name: bonjourName(), type: Config.serviceType, domain: nil,
                                  txtRecord: encodeTXT(txt))
    }

    func advertisePlace(_ place: PlaceAdvert?) async {
        await onQueue {
            self.advertisedPlace = place
            if self.advertise { self.listener?.service = self.service() }
        }
    }

    /// `<displayName>-<first 4 hex of peerID>`.
    private func bonjourName() -> String {
        "\(identity.displayName)-\(identity.peerID.prefix(4))"
    }

    // MARK: - Browser

    private func startBrowser() {
        let params = NWParameters()
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Config.serviceType, domain: nil),
                                using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.handleBrowseResults(results)
        }
        browser.stateUpdateHandler = { [weak self] state in
            guard case .failed = state, let self else { return }
            self.browser?.cancel()
            self.queue.asyncAfter(deadline: .now() + 3) { self.startBrowser() }
        }
        browser.start(queue: queue)
        self.browser = browser
    }

    private func handleBrowseResults(_ results: Set<NWBrowser.Result>) {
        var snapshot: [String: DiscoveredPeer] = [:]
        for result in results {
            guard case .bonjour(let txt) = result.metadata,
                  let peerID = txt["id"], peerID != identity.peerID else { continue }
            if let proto = txt["proto"].flatMap(Int.init), proto < WireProtocol.protocolVersion { continue }
            snapshot[peerID] = DiscoveredPeer(name: txt["name"], endpoint: result.endpoint,
                                              place: PlaceAdvert(txt: txt.dictionary))
        }
        discovered = snapshot
        dialVisiblePeers()
        pushPresence()
    }

    /// Only the lower peer ID dials, so a pair converges on one connection.
    private func dialVisiblePeers() {
        for (peerID, peer) in discovered
        where established[peerID] == nil && !hasPending(to: peerID) && identity.peerID < peerID {
            dial(peer.endpoint, expectedPeerID: peerID, dialHost: nil)
        }
    }

    // MARK: - Connections

    private func hasPending(to peerID: String) -> Bool {
        pending.contains { $0.expectedPeerID == peerID || $0.remotePeerID == peerID }
    }

    private func dial(_ endpoint: NWEndpoint, expectedPeerID: String?, dialHost: String?) {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let peer = PeerConnection(connection: NWConnection(to: endpoint, using: params),
                                  direction: .outbound, identity: identity, queue: queue)
        peer.expectedPeerID = expectedPeerID
        peer.dialHost = dialHost
        peer.delegate = self
        pending.append(peer)
        peer.start()
    }

    // MARK: - Heartbeat

    private func startHeartbeat() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Config.heartbeatInterval, repeating: Config.heartbeatInterval)
        timer.setEventHandler { [weak self] in self?.heartbeatTick() }
        timer.resume()
        heartbeatTimer = timer
    }

    private func heartbeatTick() {
        let now = Date()
        for (_, session) in established {
            if now.timeIntervalSince(session.lastActivity) > Config.staleInterval {
                session.cancel()
            } else {
                session.sendPing()
            }
        }
        dialVisiblePeers()
        for (id, assembler) in assemblers where assembler.isStalled(now: now) {
            assembler.discard()
            assemblers[id] = nil
            continuation.yield(.fileFailed(id: id))
        }
        pushPresence()
    }

    // MARK: - Presence

    private func pushPresence() {
        let now = Date()
        var list: [PeerPresence] = []
        for peerID in Set(discovered.keys).union(established.keys) {
            let session = established[peerID]
            if session == nil, let since = unreachableSince[peerID],
               now.timeIntervalSince(since) < Config.staleInterval * 2 {
                continue
            }
            list.append(PeerPresence(peerID: peerID,
                                     name: session?.remoteName ?? discovered[peerID]?.name,
                                     state: session == nil ? .visible : .connected,
                                     latency: latency[peerID],
                                     place: discovered[peerID]?.place))
        }
        continuation.yield(.presence(list.sorted { $0.peerID < $1.peerID }))
    }

    // MARK: - Files, receiving

    private func handleFileStart(_ payload: SecurePayload, on connection: PeerConnection, peerID: String) {
        let id = payload.id
        guard assemblers[id] == nil, !awaitingDecision.contains(id) else { return }
        awaitingDecision.insert(id)
        let approver = self.approver
        Task { [weak self] in
            let decision = await approver?.decide(fileStart: payload, from: peerID) ?? .refuse
            guard let self else { return }
            self.queue.async { self.apply(decision, to: payload, peerID: peerID) }
        }
    }

    private func apply(_ decision: FileDecision, to payload: SecurePayload, peerID: String) {
        awaitingDecision.remove(payload.id)
        guard let connection = established[peerID] else { return }
        let reply: FileDecisionWire
        switch decision {
        case .accept(let maxBytes):
            if let assembler = FileAssembler(fileStart: payload, peerID: peerID,
                                             maxBytes: maxBytes, store: attachments) {
                assemblers[payload.id] = assembler
                reply = .accept
            } else {
                reply = .refuse
                continuation.yield(.fileFailed(id: payload.id))
            }
        case .refuse:
            reply = .refuse
        case .alreadyHave:
            reply = .alreadyHave
        }
        connection.send(SecurePayload(kind: .fileReply, id: payload.id, fileDecision: reply))
    }

    private func handleFileChunk(_ payload: SecurePayload, on connection: PeerConnection, peerID: String) {
        guard let assembler = assemblers[payload.id], assembler.peerID == peerID else { return }
        switch assembler.append(payload) {
        case .progress(let fraction):
            continuation.yield(.fileProgress(id: payload.id, fraction: fraction))
        case .complete(let url):
            assemblers[payload.id] = nil
            continuation.yield(.fileComplete(peerID: peerID, id: payload.id, url: url))
            if connection.remoteCaps.contains(Capability.ack.rawValue) {
                connection.send(SecurePayload(kind: .ack, id: payload.id))
            }
        case .failed:
            assemblers[payload.id] = nil
            continuation.yield(.fileFailed(id: payload.id))
        }
    }

    // MARK: - TXT record (RFC 6763)

    private func encodeTXT(_ entries: [String: String]) -> Data {
        var data = Data()
        for (key, value) in entries.sorted(by: { $0.key < $1.key }) {
            let entry = Data("\(key)=\(value)".utf8)
            guard entry.count <= 255 else { continue }
            data.append(UInt8(entry.count))
            data.append(entry)
        }
        return data
    }
}

// MARK: - PeerConnectionDelegate (on the queue)

extension SessionManager: PeerConnectionDelegate {

    func peerConnection(_ c: PeerConnection, didBecomeReady peerID: String,
                        deviceID: String, name: String,
                        publicKey: Data, caps: [String], transcript: Data) {
        pending.removeAll { $0 === c }
        unreachableSince[peerID] = nil

        var opened = c
        if let existing = established[peerID], existing !== c {
            // Zombie (stale) → keep the new one. Otherwise both peers keep
            // the connection dialed by the lower peer ID.
            let existingIsStale = Date().timeIntervalSince(existing.lastActivity) > Config.heartbeatInterval * 2
            let keepOutbound = identity.peerID < peerID
            let keepNew = existingIsStale || ((c.direction == .outbound) == keepOutbound)
            let drop = keepNew ? existing : c
            opened = keepNew ? c : existing
            drop.delegate = nil
            drop.cancel()
            for (_, streamer) in streamers where streamer.peerID == peerID && keepNew {
                streamer.connectionClosed()
            }
            if !keepNew, c.dialHost == nil {
                pushPresence()
                return
            }
        }
        established[peerID] = opened
        continuation.yield(.sessionOpened(peerID: peerID, deviceID: deviceID, name: name,
                                          publicKey: publicKey, caps: caps,
                                          address: c.dialHost ?? opened.remoteAddress,
                                          transcript: opened.transcript ?? transcript))
        pushPresence()
    }

    func peerConnection(_ c: PeerConnection, didReceive payload: SecurePayload) {
        guard let peerID = c.remotePeerID, established[peerID] === c else { return }
        switch payload.kind {
        case .fileStart:
            handleFileStart(payload, on: c, peerID: peerID)
        case .fileChunk:
            handleFileChunk(payload, on: c, peerID: peerID)
        case .fileReply:
            if let streamer = streamers[payload.id], streamer.peerID == peerID,
               let decision = payload.fileDecision {
                streamer.handleReply(decision)
            }
        case .ack:
            if let streamer = streamers[payload.id], streamer.peerID == peerID {
                streamer.handleAck()
            } else {
                continuation.yield(.payload(peerID: peerID, payload))
            }
        default:
            continuation.yield(.payload(peerID: peerID, payload))
        }
    }

    func peerConnection(_ c: PeerConnection, didMeasureRoundTrip rtt: TimeInterval) {
        guard let peerID = c.remotePeerID else { return }
        latency[peerID] = latency[peerID].map { $0 * 0.7 + rtt * 0.3 } ?? rtt
        pushPresence()
    }

    func peerConnectionDidClose(_ c: PeerConnection) {
        pending.removeAll { $0 === c }
        if let peerID = c.remotePeerID, established[peerID] === c {
            established[peerID] = nil
            latency[peerID] = nil
            continuation.yield(.sessionClosed(peerID: peerID))
            for (id, assembler) in assemblers where assembler.peerID == peerID {
                assembler.discard()
                assemblers[id] = nil
                continuation.yield(.fileFailed(id: id))
            }
            for (_, streamer) in streamers where streamer.peerID == peerID {
                streamer.connectionClosed()
            }
        }
        if let peerID = c.remotePeerID ?? c.expectedPeerID, established[peerID] == nil {
            unreachableSince[peerID] = Date()
        }
        pushPresence()
    }
}

/// Resumes a continuation at most once across repeated callbacks.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !claimed else { return false }
        claimed = true
        return true
    }
}
