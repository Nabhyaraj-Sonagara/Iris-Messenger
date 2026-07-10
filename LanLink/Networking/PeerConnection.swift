import Foundation
import Network
import CryptoKit

/// Delegate callbacks. All of them are invoked on the network queue —
/// `NetworkManager` is responsible for hopping to the main thread before
/// touching UI state.
protocol PeerConnectionDelegate: AnyObject {
    /// The handshake completed: identities exchanged, session key derived.
    func peerConnection(_ connection: PeerConnection,
                        didEstablishSessionWith mac: String,
                        name: String?,
                        publicKey: Data)
    /// A decrypted application payload arrived (message or nudge).
    func peerConnection(_ connection: PeerConnection,
                        didReceive payload: SecurePayload,
                        from mac: String)
    /// A heartbeat round-trip completed; `seconds` is the measured RTT.
    func peerConnection(_ connection: PeerConnection,
                        didMeasureRoundTrip seconds: TimeInterval,
                        for mac: String)
    /// The connection ended for any reason (failure, timeout, peer close).
    func peerConnectionDidClose(_ connection: PeerConnection)
}

/// One TCP link to one peer. Wraps an `NWConnection` with:
///  - length-prefixed frame parsing,
///  - the ECDH handshake state machine,
///  - AES-GCM sealing/opening of all post-handshake traffic,
///  - the ping/pong halves of the heartbeat.
///
/// Instances are confined to the network queue: every method (and every
/// NWConnection callback) runs there, so no additional locking is needed.
final class PeerConnection {

    enum Direction { case inbound, outbound }

    let direction: Direction
    let connection: NWConnection
    weak var delegate: PeerConnectionDelegate?

    /// For outbound dials: the MAC we expect to find on the far end
    /// (used by NetworkManager to avoid dialing the same peer twice).
    var expectedMAC: String?

    private(set) var remoteMAC: String?
    private(set) var remoteName: String?
    private(set) var remotePublicKey: Data?
    private(set) var isEstablished = false

    /// Updated on every received frame. The heartbeat sweep in
    /// `NetworkManager` reaps connections whose `lastActivity` goes stale.
    private(set) var lastActivity = Date()

    private let queue: DispatchQueue
    private let crypto: CryptoManager
    private let localMAC: String
    private let localName: String
    /// Directional session keys (see `CryptoManager.sessionKeys`): sealing
    /// with `sendKey`, opening with `recvKey` means a captured ciphertext
    /// replayed back at its sender fails authentication.
    private var sendKey: SymmetricKey?
    private var recvKey: SymmetricKey?
    private var closed = false

    private static let handshakeTimeout: TimeInterval = 10

    init(connection: NWConnection,
         direction: Direction,
         queue: DispatchQueue,
         crypto: CryptoManager,
         localMAC: String,
         localName: String) {
        self.connection = connection
        self.direction = direction
        self.queue = queue
        self.crypto = crypto
        self.localMAC = localMAC
        self.localName = localName
    }

    // MARK: - Lifecycle

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                // ── E2EE HANDSHAKE, STEP 1 ──────────────────────────────
                // The dialing side opens with a plaintext `hello` carrying
                // only public material: our MAC identity, device name, and
                // Curve25519 public key. Private keys never leave a device.
                if self.direction == .outbound {
                    self.sendHandshake(.hello)
                }
                self.receiveFrame()
            case .failed, .cancelled:
                self.notifyClosed()
            default:
                break
            }
        }
        connection.start(queue: queue)

        // A peer that connects but never completes the handshake (port
        // scanner, incompatible version, MITM probing) is dropped.
        queue.asyncAfter(deadline: .now() + Self.handshakeTimeout) { [weak self] in
            guard let self, !self.isEstablished, !self.closed else { return }
            self.cancel()
        }
    }

    func cancel() {
        guard !closed else { return }
        closed = true
        connection.cancel()
        delegate?.peerConnectionDidClose(self)
    }

    /// Close initiated by the transport (state handler) rather than by us.
    private func notifyClosed() {
        guard !closed else { return }
        closed = true
        delegate?.peerConnectionDidClose(self)
    }

    // MARK: - Sending

    /// Seals a payload with the outgoing session key and writes it to the socket.
    /// Returns `false` when no established session exists yet.
    ///
    /// `whenProcessed` (fired on the network queue) reports when the
    /// transport has consumed the frame — file transfers use it to pace
    /// chunk writes so a large file never sits in the socket buffer at
    /// once. It also fires `false` on any failure path.
    @discardableResult
    func send(_ payload: SecurePayload, whenProcessed: ((Bool) -> Void)? = nil) -> Bool {
        guard isEstablished, let key = sendKey else {
            whenProcessed?(false)
            return false
        }
        do {
            let plaintext = try WireCoding.encoder.encode(payload)
            let ciphertext = try crypto.seal(plaintext, using: key)
            return sendFrame(WirePacket(type: .sealed,
                                        senderMAC: localMAC,
                                        senderName: nil,
                                        publicKey: nil,
                                        ciphertext: ciphertext),
                             whenProcessed: whenProcessed)
        } catch {
            whenProcessed?(false)
            return false
        }
    }

    /// ── HEARTBEAT, SENDER SIDE ──────────────────────────────────────────
    /// Sends our current clock inside an *encrypted* ping. The peer echoes
    /// the value back in a pong, so RTT = (our clock at pong) − (echoed
    /// value). No clock synchronization between machines is required
    /// because only the sender's clock is ever compared with itself.
    func sendPing() {
        send(SecurePayload(kind: .ping,
                           id: UUID(),
                           text: nil,
                           isWhisper: false,
                           sentAt: Date().timeIntervalSince1970,
                           echo: nil))
    }

    private func sendHandshake(_ type: PacketType) {
        sendFrame(WirePacket(type: type,
                             senderMAC: localMAC,
                             senderName: localName,
                             publicKey: crypto.publicKeyData,
                             ciphertext: nil))
    }

    /// Returns `false` if the packet could not be framed (e.g. oversized) —
    /// callers must not report such a payload as sent.
    @discardableResult
    private func sendFrame(_ packet: WirePacket, whenProcessed: ((Bool) -> Void)? = nil) -> Bool {
        guard let data = try? FrameCodec.frame(packet) else {
            whenProcessed?(false)
            return false
        }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if error != nil {
                self?.cancel()
                whenProcessed?(false)
            } else {
                whenProcessed?(true)
            }
        })
        return true
    }

    // MARK: - Receiving

    /// Reads exactly one length header, then exactly one frame body, then
    /// recurses. Any malformed input tears the connection down — on an
    /// authenticated-encryption channel, garbage means either corruption
    /// or an active attacker, and both get the same treatment.
    private func receiveFrame() {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, _, error in
            guard let self, !self.closed else { return }
            guard error == nil, let header, header.count == 4 else {
                self.cancel()
                return
            }
            let length = FrameCodec.length(from: header)
            guard length > 0, length <= FrameCodec.maxFrameLength else {
                self.cancel()
                return
            }
            self.connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] body, _, _, error in
                guard let self, !self.closed else { return }
                guard error == nil, let body, body.count == length,
                      let packet = try? WireCoding.decoder.decode(WirePacket.self, from: body) else {
                    self.cancel()
                    return
                }
                self.handle(packet)
                if !self.closed { self.receiveFrame() }
            }
        }
    }

    // MARK: - Packet handling

    private func handle(_ packet: WirePacket) {
        lastActivity = Date()

        // Refuse loopback: a device must never handshake with itself
        // (can happen when Bonjour reflects our own advertisement).
        if packet.type != .sealed, MACAddress.normalize(packet.senderMAC) == localMAC {
            cancel()
            return
        }

        switch packet.type {
        case .hello:
            // ── E2EE HANDSHAKE, STEP 2 (responder) ──────────────────────
            // We learned the initiator's public key. Derive the shared
            // session key via ECDH + HKDF, then answer with our own
            // public material so the initiator can do the same.
            guard direction == .inbound, !isEstablished,
                  establishSession(from: packet) else {
                cancel()
                return
            }
            sendHandshake(.helloAck)
            finishHandshake()

        case .helloAck:
            // ── E2EE HANDSHAKE, STEP 3 (initiator) ──────────────────────
            // Symmetric to step 2: both sides now hold the same AES key,
            // derived independently — the key itself never crossed the wire.
            guard direction == .outbound, !isEstablished,
                  establishSession(from: packet) else {
                cancel()
                return
            }
            finishHandshake()

        case .sealed:
            guard isEstablished, let key = recvKey, let mac = remoteMAC,
                  let ciphertext = packet.ciphertext else { return }
            guard let plaintext = try? crypto.open(ciphertext, using: key),
                  let payload = try? WireCoding.decoder.decode(SecurePayload.self, from: plaintext) else {
                // Failed authentication tag ⇒ wrong key or tampering (incl. replay/reflection).
                cancel()
                return
            }
            dispatch(payload, from: mac)
        }
    }

    /// Captures the peer's identity and derives directional AES session keys.
    private func establishSession(from packet: WirePacket) -> Bool {
        guard let peerKey = packet.publicKey, !packet.senderMAC.isEmpty else { return false }
        let mac = MACAddress.normalize(packet.senderMAC)
        guard let (send, recv) = try? crypto.sessionKeys(peerPublicKey: peerKey,
                                                         localID: localMAC,
                                                         remoteID: mac,
                                                         isInitiator: direction == .outbound) else { return false }
        remoteMAC = mac
        remoteName = packet.senderName
        remotePublicKey = peerKey
        sendKey = send
        recvKey = recv
        return true
    }

    private func finishHandshake() {
        isEstablished = true
        if let mac = remoteMAC, let key = remotePublicKey {
            delegate?.peerConnection(self, didEstablishSessionWith: mac,
                                     name: remoteName, publicKey: key)
        }
    }

    private func dispatch(_ payload: SecurePayload, from mac: String) {
        switch payload.kind {
        case .message, .nudge, .typing, .fileStart, .fileChunk:
            delegate?.peerConnection(self, didReceive: payload, from: mac)

        case .unknown:
            // A newer peer sent a kind we don't understand. It decrypted and
            // authenticated fine, so the session is healthy — just skip it.
            break

        case .ping:
            // ── HEARTBEAT, RESPONDER SIDE ────────────────────────────────
            // Echo the sender's clock straight back. The pong is sealed
            // like all other traffic, so heartbeats are indistinguishable
            // from chat on the wire.
            send(SecurePayload(kind: .pong,
                               id: UUID(),
                               text: nil,
                               isWhisper: false,
                               sentAt: Date().timeIntervalSince1970,
                               echo: payload.sentAt))

        case .pong:
            // RTT = our clock now − the clock value we embedded in the ping.
            if let echo = payload.echo {
                let rtt = max(0, Date().timeIntervalSince1970 - echo)
                delegate?.peerConnection(self, didMeasureRoundTrip: rtt, for: mac)
            }
        }
    }
}
