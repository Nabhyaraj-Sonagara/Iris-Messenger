import Foundation
import Network

/// Owns everything network-side:
///  - an `NWListener` advertising `_lanlink._tcp` over Bonjour (with the
///    device's MAC identity + public key in the TXT record),
///  - an `NWBrowser` discovering peers the same way,
///  - one `PeerConnection` (encrypted session) per reachable peer,
///  - the heartbeat loop driving presence dots and latency bars,
///  - an outbox that holds messages while a session is being established.
///
/// THREADING MODEL: all internal state is confined to `queue` (a serial
/// background queue). Every public method hops onto it; every UI-facing
/// callback (`onPresenceChange`, `onMessage`, …) is dispatched to the main
/// queue before firing. Views and view models never touch network state
/// directly and network code never touches the UI thread.
final class NetworkManager {

    private enum Config {
        static let serviceType = "_lanlink._tcp"
        /// Fixed port so "Add Device by MAC/IP" can dial without discovery.
        static let port: UInt16 = 42424
        /// ── HEARTBEAT CADENCE ──
        /// Ping every live session every 5 s…
        static let heartbeatInterval: TimeInterval = 5
        /// …and declare a session dead after 15 s of silence (3 missed
        /// beats). Bonjour presence usually catches departures first; this
        /// catches sleep, crashes, and cable pulls that mDNS misses.
        static let staleInterval: TimeInterval = 15
        /// How long a queued message may wait for a session before failing.
        static let sendTimeout: TimeInterval = 10
    }

    /// This device's identity (MAC, hashed ID, display name).
    let identity = LocalIdentity()

    // MARK: UI-facing callbacks — always invoked on the MAIN queue.

    /// Full snapshot of currently-online peers (absent ⇒ offline).
    var onPresenceChange: (([PeerPresence]) -> Void)?
    /// A chat message arrived: (peer MAC, peer name, decrypted payload).
    var onMessage: ((String, String?, SecurePayload) -> Void)?
    /// A nudge arrived: (peer MAC, peer name).
    var onNudge: ((String, String?) -> Void)?
    /// A handshake completed: (peer MAC, peer name, peer public key).
    /// The view model uses this for TOFU key pinning.
    var onHandshake: ((String, String?, Data) -> Void)?
    /// An incoming file transfer announced itself:
    /// (peer MAC, peer name, the `fileStart` payload).
    var onFileStart: ((String, String?, SecurePayload) -> Void)?
    /// Attachment transfer progress 0…1, keyed by transfer/message ID.
    /// Fires for both outgoing sends and incoming receives.
    var onFileProgress: ((UUID, Double) -> Void)?
    /// An incoming file finished assembling:
    /// (peer MAC, transfer ID, file name, the complete bytes).
    var onFileComplete: ((String, UUID, String, Data) -> Void)?
    /// A file transfer in either direction failed or stalled: transfer ID.
    var onFileFailed: ((UUID) -> Void)?
    /// The peer's typing state changed: (peer MAC, isTyping).
    var onTyping: ((String, Bool) -> Void)?

    // MARK: Private state — touched only on `queue`.

    private let crypto = CryptoManager()
    private let queue = DispatchQueue(label: "com.lanlink.network", qos: .userInitiated)

    private var listener: NWListener?
    private var browser: NWBrowser?
    private var heartbeatTimer: DispatchSourceTimer?

    /// Established (post-handshake) sessions, keyed by peer MAC.
    private var established: [String: PeerConnection] = [:]
    /// Connections still connecting or mid-handshake.
    private var pending: [PeerConnection] = []
    /// Peers currently visible via Bonjour, keyed by MAC (from TXT record).
    private var discovered: [String: DiscoveredPeer] = [:]
    /// Exponentially-smoothed round-trip latency per peer.
    private var latency: [String: TimeInterval] = [:]
    /// Messages waiting for a session, per peer.
    private var outbox: [String: [PendingSend]] = [:]
    /// Outgoing files waiting for a session, per peer.
    private var fileOutbox: [String: [OutgoingFile]] = [:]
    /// Incoming file transfers being assembled, keyed by transfer ID.
    private var incomingFiles: [UUID: IncomingFile] = [:]
    /// Peers whose session recently died or whose dial recently failed.
    /// A Bonjour record can outlive the actual peer by minutes (sleep,
    /// cable pull) — this suppresses the green dot until a live session
    /// proves the peer reachable again.
    private var unreachableSince: [String: Date] = [:]

    private struct DiscoveredPeer {
        var name: String?
        var endpoint: NWEndpoint
    }

    private struct PendingSend {
        let payload: SecurePayload
        let hostHint: String?
        let enqueuedAt: Date
        let completion: ((Bool) -> Void)?
    }

    private struct OutgoingFile {
        let id: UUID
        let name: String
        let data: Data
        let isWhisper: Bool
        let hostHint: String?
        let enqueuedAt: Date
        let completion: ((Bool) -> Void)?
    }

    private struct IncomingFile {
        let mac: String
        let name: String
        let size: Int
        let totalChunks: Int
        var buffer: Data
        var nextChunk: Int
        var lastChunkAt: Date
    }

    // MARK: - Lifecycle

    func start() {
        queue.async {
            self.startListener()
            self.startBrowser()
            self.startHeartbeat()
        }
    }

    func stop() {
        queue.async {
            self.heartbeatTimer?.cancel()
            self.heartbeatTimer = nil
            self.browser?.cancel()
            self.listener?.cancel()
            (self.pending + Array(self.established.values)).forEach { $0.cancel() }
        }
    }

    // MARK: - Public sending API (callable from any thread)

    /// Encrypts and delivers a chat message. If no session exists, the
    /// message waits in the outbox while a connection is attempted; the
    /// completion fires `false` if nothing is established within the
    /// timeout. `hostHint` is the contact's last known IP for the
    /// manual-connection path (mDNS blocked).
    func sendMessage(_ text: String,
                     isWhisper: Bool,
                     id: UUID,
                     to mac: String,
                     hostHint: String? = nil,
                     completion: ((Bool) -> Void)? = nil) {
        queue.async {
            let payload = SecurePayload(kind: .message,
                                        id: id,
                                        text: text,
                                        isWhisper: isWhisper,
                                        sentAt: Date().timeIntervalSince1970,
                                        echo: nil)
            self.deliver(payload, to: MACAddress.normalize(mac),
                         hostHint: hostHint, completion: completion)
        }
    }

    /// The "Nudge": a contentless encrypted payload that makes the peer's
    /// menu bar icon bounce and plays a sound on their machine.
    func sendNudge(to mac: String, hostHint: String? = nil) {
        queue.async {
            let payload = SecurePayload(kind: .nudge,
                                        id: UUID(),
                                        text: nil,
                                        isWhisper: false,
                                        sentAt: Date().timeIntervalSince1970,
                                        echo: nil)
            self.deliver(payload, to: MACAddress.normalize(mac),
                         hostHint: hostHint, completion: nil)
        }
    }

    /// Encrypts and streams a file to a peer. The file is split into
    /// chunks that stay under the frame ceiling; each chunk is sent only
    /// after the transport consumed the previous one (backpressure), with
    /// progress reported via `onFileProgress`. If no session exists the
    /// file waits in the outbox like a message and fails after the same
    /// timeout.
    func sendFile(_ data: Data,
                  named name: String,
                  isWhisper: Bool,
                  id: UUID,
                  to mac: String,
                  hostHint: String? = nil,
                  completion: ((Bool) -> Void)? = nil) {
        queue.async {
            let mac = MACAddress.normalize(mac)
            let file = OutgoingFile(id: id,
                                    name: name,
                                    data: data,
                                    isWhisper: isWhisper,
                                    hostHint: hostHint,
                                    enqueuedAt: Date(),
                                    completion: completion)
            if self.established[mac] != nil {
                self.stream(file, to: mac)
            } else {
                self.fileOutbox[mac, default: []].append(file)
                self.attemptConnection(to: mac, hostHint: hostHint)
            }
        }
    }

    /// Relays keyboard activity for the "typing…" indicator. Best-effort:
    /// only sent over live sessions and never queued — a stale typing
    /// signal is worse than none.
    func sendTyping(_ isTyping: Bool, to mac: String) {
        queue.async {
            guard let session = self.established[MACAddress.normalize(mac)] else { return }
            session.send(SecurePayload(kind: .typing,
                                       id: UUID(),
                                       text: nil,
                                       isWhisper: false,
                                       sentAt: Date().timeIntervalSince1970,
                                       echo: nil,
                                       isTyping: isTyping))
        }
    }

    /// Manual connection for networks where mDNS is filtered: dial an
    /// IP/host directly on LanLink's fixed port.
    func connect(toHost host: String, expectedMAC: String?) {
        queue.async {
            let trimmed = host.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return }
            let mac = expectedMAC.map(MACAddress.normalize)
            if let mac, self.established[mac] != nil { return }
            let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(trimmed),
                                               port: NWEndpoint.Port(rawValue: Config.port)!)
            self.dial(endpoint, expectedMAC: mac)
        }
    }

    // MARK: - Listener (advertising + inbound connections)

    private func startListener() {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        params.allowLocalEndpointReuse = true

        let listener: NWListener
        do {
            listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Config.port)!)
        } catch {
            // Port taken (another LanLink instance?) — fall back to an
            // ephemeral port. Bonjour discovery still works; only direct
            // manual dialing to the fixed port won't reach this instance.
            guard let fallback = try? NWListener(using: params) else { return }
            listener = fallback
        }

        // Advertise identity in the TXT record so browsers can map the
        // Bonjour endpoint → MAC (and pre-learn the public key) without
        // opening a connection. Swap `identity.macAddress` for
        // `identity.hashedID` here + in LocalIdentity to avoid broadcasting
        // the raw hardware address.
        listener.service = NWListener.Service(name: bonjourName(),
                                              type: Config.serviceType,
                                              domain: nil,
                                              txtRecord: encodeTXT([
                                                "mac": identity.macAddress,
                                                "name": identity.displayName,
                                                "pk": crypto.publicKeyData.base64EncodedString()
                                              ]))

        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            let peer = PeerConnection(connection: connection,
                                      direction: .inbound,
                                      queue: self.queue,
                                      crypto: self.crypto,
                                      localMAC: self.identity.macAddress,
                                      localName: self.identity.displayName)
            peer.delegate = self
            self.pending.append(peer)
            peer.start()
        }

        listener.stateUpdateHandler = { [weak self] state in
            // If the listener dies (e.g. network stack reset), restart it
            // after a short pause so advertising resumes automatically.
            if case .failed = state {
                self?.queue.asyncAfter(deadline: .now() + 3) { self?.startListener() }
            }
        }

        listener.start(queue: queue)
        self.listener = listener
    }

    /// Service instance name: human-readable and unique per device.
    private func bonjourName() -> String {
        let suffix = identity.macAddress.replacingOccurrences(of: ":", with: "").suffix(4)
        return "\(identity.displayName)-\(suffix)"
    }

    // MARK: - Browser (discovery)

    private func startBrowser() {
        let params = NWParameters()
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Config.serviceType, domain: nil),
                                using: params)

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.handleBrowseResults(results)
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                self?.browser?.cancel()
                self?.queue.asyncAfter(deadline: .now() + 3) { self?.startBrowser() }
            }
        }

        browser.start(queue: queue)
        self.browser = browser
    }

    private func handleBrowseResults(_ results: Set<NWBrowser.Result>) {
        var snapshot: [String: DiscoveredPeer] = [:]
        for result in results {
            guard case .bonjour(let txt) = result.metadata,
                  let rawMAC = txt["mac"] else { continue }
            let mac = MACAddress.normalize(rawMAC)
            guard mac != identity.macAddress else { continue } // our own advert
            snapshot[mac] = DiscoveredPeer(name: txt["name"], endpoint: result.endpoint)
        }
        discovered = snapshot

        // Eagerly build sessions to visible peers so presence dots and
        // latency bars are live before the first message. Tie-break: only
        // the lexicographically smaller MAC dials, so the pair ends up with
        // exactly one TCP connection instead of two.
        for (mac, peer) in snapshot
        where established[mac] == nil && !hasPending(to: mac) && identity.macAddress < mac {
            dial(peer.endpoint, expectedMAC: mac)
        }

        pushPresence()
    }

    // MARK: - Connection management

    private func hasPending(to mac: String) -> Bool {
        pending.contains { $0.expectedMAC == mac || $0.remoteMAC == mac }
    }

    private func dial(_ endpoint: NWEndpoint, expectedMAC: String?) {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let peer = PeerConnection(connection: NWConnection(to: endpoint, using: params),
                                  direction: .outbound,
                                  queue: queue,
                                  crypto: crypto,
                                  localMAC: identity.macAddress,
                                  localName: identity.displayName)
        peer.expectedMAC = expectedMAC
        peer.delegate = self
        pending.append(peer)
        peer.start()
    }

    /// Try to get a session to `mac` using whatever we know: a live Bonjour
    /// endpoint first, the manual host hint second.
    private func attemptConnection(to mac: String, hostHint: String?) {
        guard established[mac] == nil, !hasPending(to: mac) else { return }
        if let peer = discovered[mac] {
            dial(peer.endpoint, expectedMAC: mac)
        } else if let host = hostHint, !host.isEmpty {
            let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host),
                                               port: NWEndpoint.Port(rawValue: Config.port)!)
            dial(endpoint, expectedMAC: mac)
        }
        // Otherwise: unreachable right now; the outbox sweep will fail the
        // queued sends once the timeout elapses.
    }

    private func deliver(_ payload: SecurePayload,
                         to mac: String,
                         hostHint: String?,
                         completion: ((Bool) -> Void)?) {
        if let session = established[mac], session.send(payload) {
            notifyMain { completion?(true) }
            return
        }
        outbox[mac, default: []].append(PendingSend(payload: payload,
                                                    hostHint: hostHint,
                                                    enqueuedAt: Date(),
                                                    completion: completion))
        attemptConnection(to: mac, hostHint: hostHint)
    }

    private func flushOutbox(for mac: String) {
        guard let session = established[mac] else { return }
        if let queued = outbox[mac] {
            outbox[mac] = nil
            for item in queued {
                let ok = session.send(item.payload)
                notifyMain { item.completion?(ok) }
            }
        }
        if let files = fileOutbox[mac] {
            fileOutbox[mac] = nil
            for file in files { stream(file, to: mac) }
        }
    }

    // MARK: - File transfer, outgoing

    /// Streams one file over the established session: a `fileStart` header,
    /// then the chunks in order. Each chunk is dispatched from the previous
    /// chunk's contentProcessed callback, so the transfer is paced by the
    /// socket instead of dumping the whole file into the send buffer.
    private func stream(_ file: OutgoingFile, to mac: String) {
        guard let session = established[mac] else {
            notifyMain { file.completion?(false); self.onFileFailed?(file.id) }
            return
        }
        let totalChunks = max(1, (file.data.count + FileTransferConfig.chunkSize - 1)
                                 / FileTransferConfig.chunkSize)
        let header = SecurePayload(kind: .fileStart,
                                   id: file.id,
                                   text: nil,
                                   isWhisper: file.isWhisper,
                                   sentAt: Date().timeIntervalSince1970,
                                   echo: nil,
                                   fileName: file.name,
                                   fileSize: file.data.count,
                                   totalChunks: totalChunks)
        guard session.send(header) else {
            notifyMain { file.completion?(false); self.onFileFailed?(file.id) }
            return
        }
        sendChunk(0, of: file, totalChunks: totalChunks, over: session)
    }

    /// One step of the paced stream. If the session dies mid-transfer the
    /// chunk's callback reports failure and the chain stops (transfers are
    /// not resumed across reconnects — the user retries).
    private func sendChunk(_ index: Int,
                           of file: OutgoingFile,
                           totalChunks: Int,
                           over session: PeerConnection) {
        if index == totalChunks {
            notifyMain {
                self.onFileProgress?(file.id, 1)
                file.completion?(true)
            }
            return
        }
        let lower = index * FileTransferConfig.chunkSize
        let upper = min(file.data.count, lower + FileTransferConfig.chunkSize)
        let payload = SecurePayload(kind: .fileChunk,
                                    id: file.id,
                                    text: nil,
                                    isWhisper: false,
                                    sentAt: Date().timeIntervalSince1970,
                                    echo: nil,
                                    chunkIndex: index,
                                    chunk: file.data.subdata(in: lower..<upper))
        session.send(payload) { [weak self] processed in
            guard let self else { return }
            guard processed else {
                self.notifyMain { file.completion?(false); self.onFileFailed?(file.id) }
                return
            }
            self.notifyMain {
                self.onFileProgress?(file.id, Double(index + 1) / Double(totalChunks))
            }
            self.sendChunk(index + 1, of: file, totalChunks: totalChunks, over: session)
        }
    }

    // MARK: - File transfer, incoming assembly

    private func handleFileStart(_ payload: SecurePayload, from mac: String, senderName: String?) {
        guard let name = payload.fileName,
              let size = payload.fileSize, size >= 0, size <= FileTransferConfig.maxFileBytes,
              let totalChunks = payload.totalChunks, totalChunks >= 1,
              // A peer can't announce more chunks than the size implies —
              // rejects absurd allocations up front.
              totalChunks <= size / FileTransferConfig.chunkSize + 1
        else { return }
        incomingFiles[payload.id] = IncomingFile(mac: mac,
                                                 name: name,
                                                 size: size,
                                                 totalChunks: totalChunks,
                                                 buffer: Data(),
                                                 nextChunk: 0,
                                                 lastChunkAt: Date())
        notifyMain { self.onFileStart?(mac, senderName, payload) }
    }

    private func handleFileChunk(_ payload: SecurePayload, from mac: String) {
        guard var transfer = incomingFiles[payload.id], transfer.mac == mac,
              let index = payload.chunkIndex, let chunk = payload.chunk else { return }
        // TCP delivers in order, so a gap means the sender restarted or the
        // stream is corrupt; oversize means the header lied. Abandon either way.
        guard index == transfer.nextChunk,
              transfer.buffer.count + chunk.count <= transfer.size else {
            incomingFiles[payload.id] = nil
            notifyMain { self.onFileFailed?(payload.id) }
            return
        }
        transfer.buffer.append(chunk)
        transfer.nextChunk += 1
        transfer.lastChunkAt = Date()

        if transfer.nextChunk == transfer.totalChunks {
            incomingFiles[payload.id] = nil
            guard transfer.buffer.count == transfer.size else {
                notifyMain { self.onFileFailed?(payload.id) }
                return
            }
            let assembled = transfer
            notifyMain { self.onFileComplete?(mac, payload.id, assembled.name, assembled.buffer) }
        } else {
            incomingFiles[payload.id] = transfer
            let fraction = Double(transfer.nextChunk) / Double(transfer.totalChunks)
            notifyMain { self.onFileProgress?(payload.id, fraction) }
        }
    }

    // MARK: - Heartbeat

    private func startHeartbeat() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Config.heartbeatInterval,
                       repeating: Config.heartbeatInterval)
        timer.setEventHandler { [weak self] in self?.heartbeatTick() }
        timer.resume()
        heartbeatTimer = timer
    }

    /// ── HEARTBEAT LOOP (every 5 s) ──────────────────────────────────────
    /// 1. Ping every live session. Pings are AES-GCM sealed like all other
    ///    traffic; the peer's pong lets `PeerConnection` measure RTT, which
    ///    feeds the signal-strength bars.
    /// 2. Reap sessions that have been silent for `staleInterval` — the
    ///    peer slept, crashed, or left the network. Their presence dot
    ///    flips to gray on the next push.
    /// 3. Expire outbox entries that never found a session (mark the
    ///    message failed in the UI) and retry connections for the rest.
    private func heartbeatTick() {
        let now = Date()

        for (_, session) in established {
            if now.timeIntervalSince(session.lastActivity) > Config.staleInterval {
                session.cancel() // triggers didClose → presence update
            } else {
                session.sendPing()
            }
        }

        // Re-dial peers that are Bonjour-visible but have no session — this
        // recovers reaped links as soon as the peer is really back, and
        // retries dials that failed transiently. Same tie-break as discovery
        // so the pair still converges on a single TCP connection.
        for (mac, peer) in discovered
        where established[mac] == nil && !hasPending(to: mac) && identity.macAddress < mac {
            dial(peer.endpoint, expectedMAC: mac)
        }

        for (mac, sends) in outbox {
            let expired = sends.filter { now.timeIntervalSince($0.enqueuedAt) > Config.sendTimeout }
            let alive = sends.filter { now.timeIntervalSince($0.enqueuedAt) <= Config.sendTimeout }
            outbox[mac] = alive.isEmpty ? nil : alive
            for item in expired {
                notifyMain { item.completion?(false) }
            }
            if let next = alive.first {
                attemptConnection(to: mac, hostHint: next.hostHint)
            }
        }

        // Queued file sends expire on the same clock as messages…
        for (mac, files) in fileOutbox {
            let expired = files.filter { now.timeIntervalSince($0.enqueuedAt) > Config.sendTimeout }
            let alive = files.filter { now.timeIntervalSince($0.enqueuedAt) <= Config.sendTimeout }
            fileOutbox[mac] = alive.isEmpty ? nil : alive
            for file in expired {
                notifyMain { file.completion?(false); self.onFileFailed?(file.id) }
            }
            if let next = alive.first {
                attemptConnection(to: mac, hostHint: next.hostHint)
            }
        }

        // …and half-assembled incoming transfers that stopped making
        // progress are abandoned (the sender died; transfers don't resume).
        for (id, transfer) in incomingFiles
        where now.timeIntervalSince(transfer.lastChunkAt) > FileTransferConfig.stallTimeout {
            incomingFiles[id] = nil
            notifyMain { self.onFileFailed?(id) }
        }

        pushPresence()
    }

    // MARK: - Presence

    private func pushPresence() {
        let macs = Set(discovered.keys).union(established.keys)
        let list = macs.map { mac in
            // Online means: a live encrypted session exists, OR the peer is
            // Bonjour-visible and we haven't just watched a session/dial to
            // it die. Purely record-based presence goes stale for minutes
            // after a sleep or cable pull; the heartbeat is the truth.
            let hasSession = established[mac] != nil
            let recentlyUnreachable = unreachableSince[mac]
                .map { Date().timeIntervalSince($0) < Config.staleInterval * 2 } ?? false
            return PeerPresence(mac: mac,
                                name: established[mac]?.remoteName ?? discovered[mac]?.name,
                                isOnline: hasSession || !recentlyUnreachable,
                                latency: latency[mac])
        }
        notifyMain { self.onPresenceChange?(list) }
    }

    private func notifyMain(_ block: @escaping () -> Void) {
        DispatchQueue.main.async(execute: block)
    }

    // MARK: - TXT record helpers (RFC 6763 wire format)

    /// Bonjour TXT records are a sequence of length-prefixed "key=value"
    /// strings. Encoding manually keeps us independent of NWTXTRecord's
    /// initializer availability across SDK versions.
    private func encodeTXT(_ entries: [String: String]) -> Data {
        var data = Data()
        for (key, value) in entries {
            let entry = Data("\(key)=\(value)".utf8)
            guard entry.count <= 255 else { continue }
            data.append(UInt8(entry.count))
            data.append(entry)
        }
        return data
    }
}

// MARK: - PeerConnectionDelegate (runs on the network queue)

extension NetworkManager: PeerConnectionDelegate {

    func peerConnection(_ connection: PeerConnection,
                        didEstablishSessionWith mac: String,
                        name: String?,
                        publicKey: Data) {
        pending.removeAll { $0 === connection }
        unreachableSince[mac] = nil // a live handshake is proof of reachability

        if let existing = established[mac], existing !== connection {
            // Two established connections to the same peer. Two causes:
            //  1. A quiet zombie: the peer rebooted/crashed and reconnected
            //     while the old session hadn't been reaped yet. The old one
            //     is dead by definition — always keep the fresh handshake.
            //  2. Simultaneous dial around the tie-break window: both links
            //     are live, so resolve deterministically — both peers keep
            //     the connection dialed by the smaller MAC.
            let existingIsStale = Date().timeIntervalSince(existing.lastActivity) > Config.heartbeatInterval * 2
            let keepOutbound = identity.macAddress < mac
            let keepNew = existingIsStale || ((connection.direction == .outbound) == keepOutbound)
            let keep = keepNew ? connection : existing
            let drop = keepNew ? existing : connection
            drop.delegate = nil // silence its close callback
            drop.cancel()
            established[mac] = keep
        } else {
            established[mac] = connection
        }

        flushOutbox(for: mac)
        notifyMain { self.onHandshake?(mac, name, publicKey) }
        pushPresence()
    }

    func peerConnection(_ connection: PeerConnection,
                        didReceive payload: SecurePayload,
                        from mac: String) {
        let name = connection.remoteName
        switch payload.kind {
        case .message:
            notifyMain { self.onMessage?(mac, name, payload) }
        case .nudge:
            notifyMain { self.onNudge?(mac, name) }
        case .typing:
            let isTyping = payload.isTyping ?? false
            notifyMain { self.onTyping?(mac, isTyping) }
        case .fileStart:
            handleFileStart(payload, from: mac, senderName: name)
        case .fileChunk:
            handleFileChunk(payload, from: mac)
        case .ping, .pong:
            break // handled inside PeerConnection
        case .unknown:
            break // newer peer; ignored for forward compatibility
        }
    }

    func peerConnection(_ connection: PeerConnection,
                        didMeasureRoundTrip seconds: TimeInterval,
                        for mac: String) {
        // Exponential moving average keeps the signal bars steady instead
        // of flickering on every measurement.
        if let previous = latency[mac] {
            latency[mac] = previous * 0.7 + seconds * 0.3
        } else {
            latency[mac] = seconds
        }
        pushPresence()
    }

    func peerConnectionDidClose(_ connection: PeerConnection) {
        pending.removeAll { $0 === connection }
        if let mac = connection.remoteMAC, established[mac] === connection {
            established[mac] = nil
            latency[mac] = nil
        }
        // A dead session or failed dial marks the peer unreachable so a
        // lingering Bonjour record can't keep its dot green (cleared the
        // moment any new handshake with it completes).
        if let mac = connection.remoteMAC ?? connection.expectedMAC,
           established[mac] == nil {
            unreachableSince[mac] = Date()
            // Fail that peer's half-assembled incoming transfers right away
            // rather than waiting for the stall sweep — chunks can't resume
            // on a new session.
            for (id, transfer) in incomingFiles where transfer.mac == mac {
                incomingFiles[id] = nil
                notifyMain { self.onFileFailed?(id) }
            }
        }
        pushPresence()
    }
}
