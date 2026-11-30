import Foundation
import Network
import CryptoKit
import os

/// Delegate callbacks, all invoked on the connection's queue.
protocol PeerConnectionDelegate: AnyObject {
    func peerConnection(_ c: PeerConnection, didBecomeReady peerID: String,
                        deviceID: String, name: String,
                        publicKey: Data, caps: [String], transcript: Data)
    func peerConnection(_ c: PeerConnection, didReceive payload: SecurePayload)
    func peerConnection(_ c: PeerConnection, didMeasureRoundTrip rtt: TimeInterval)
    func peerConnectionDidClose(_ c: PeerConnection)
}

/// One TCP session to one peer: framing, handshake v2 (Technical Plan §3),
/// sealing through `Sealer`, and the ping/pong heartbeat.
///
/// Confined to `queue`: every method and every NWConnection callback runs
/// there. It is marked `@unchecked Sendable` only so Network's `@Sendable`
/// callbacks can capture it; it never leaves the queue.
final class PeerConnection: @unchecked Sendable {

    enum Direction: Sendable { case inbound, outbound }

    private static let log = Logger(subsystem: "com.lanlink.app", category: "peer")
    static let handshakeTimeout: TimeInterval = 10

    let direction: Direction
    let connection: NWConnection
    weak var delegate: PeerConnectionDelegate?

    /// Outbound dials: the peer ID we expect (from Bonjour). A different
    /// peer ID closes the connection.
    var expectedPeerID: String?
    /// Outbound dials from `connect(toHost:)`: the host as typed.
    var dialHost: String?

    private(set) var remotePeerID: String?
    private(set) var remoteDeviceID: String?
    private(set) var remoteName: String?
    private(set) var remoteStaticKey: Data?
    private(set) var remoteCaps: [String] = []
    private(set) var transcript: Data?
    private(set) var isEstablished = false
    private(set) var lastActivity = Date()

    private let identity: Identity
    private let queue: DispatchQueue
    private let ephemeral = Curve25519.KeyAgreement.PrivateKey()
    private var sentHelloBytes: Data?
    private var sealer: Sealer?
    private var closed = false

    init(connection: NWConnection, direction: Direction, identity: Identity, queue: DispatchQueue) {
        self.connection = connection
        self.direction = direction
        self.identity = identity
        self.queue = queue
    }

    // MARK: - Lifecycle

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                if self.direction == .outbound { self.sendHello(type: .hello) }
                self.receiveFrame()
            case .failed, .cancelled:
                self.notifyClosed()
            default:
                break
            }
        }
        connection.start(queue: queue)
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

    private func notifyClosed() {
        guard !closed else { return }
        closed = true
        delegate?.peerConnectionDidClose(self)
    }

    /// The remote IP for presence and `lastKnownAddress`, if resolved.
    var remoteAddress: String? {
        if let dialHost { return dialHost }
        let endpoint = connection.currentPath?.remoteEndpoint ?? connection.endpoint
        guard case .hostPort(let host, _) = endpoint else { return nil }
        switch host {
        case .ipv4(let address): return "\(address)"
        case .ipv6(let address): return "\(address)".components(separatedBy: "%").first
        case .name(let name, _): return name
        @unknown default: return nil
        }
    }

    // MARK: - Sending

    /// Seals and writes a payload. Returns `false` when no session is
    /// established or the frame is oversized. `whenProcessed` reports when
    /// the transport consumed the frame (file pacing).
    @discardableResult
    func send(_ payload: SecurePayload, whenProcessed: ((Bool) -> Void)? = nil) -> Bool {
        guard isEstablished else {
            whenProcessed?(false)
            return false
        }
        return sendSealed(payload, whenProcessed: whenProcessed)
    }

    func sendPing() {
        send(SecurePayload(kind: .ping))
    }

    private func sendSealed(_ payload: SecurePayload, whenProcessed: ((Bool) -> Void)? = nil) -> Bool {
        guard let sealer else {
            whenProcessed?(false)
            return false
        }
        do {
            let plaintext = try WireCoding.encoder().encode(payload)
            let body = try FrameCodec.encodeBody(WirePacket(type: .sealed, peerID: identity.peerID,
                                                            ciphertext: sealer.seal(plaintext)))
            writeFrame(body, whenProcessed: whenProcessed)
            return true
        } catch SealerError.counterExhausted {
            whenProcessed?(false)
            cancel()
            return false
        } catch {
            whenProcessed?(false)
            return false
        }
    }

    private func sendHello(type: PacketType) {
        let packet = WirePacket(type: type,
                                peerID: identity.peerID,
                                proto: WireProtocol.protocolVersion,
                                caps: Capability.advertisedRaw,
                                staticKey: identity.publicKey,
                                ephemeralKey: ephemeral.publicKey.rawRepresentation)
        guard let body = try? FrameCodec.encodeBody(packet) else { cancel(); return }
        sentHelloBytes = body
        writeFrame(body)
    }

    private func writeFrame(_ body: Data, whenProcessed: ((Bool) -> Void)? = nil) {
        let data = FrameCodec.frame(body: body)
        // The callback runs on this connection's queue, like everything else here.
        let callback = QueueConfined(whenProcessed)
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if error != nil {
                self?.cancel()
                callback.value?(false)
            } else {
                callback.value?(true)
            }
        })
    }

    // MARK: - Receiving

    private func receiveFrame() {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, _, error in
            guard let self, !self.closed else { return }
            guard error == nil, let header, header.count == 4 else { self.cancel(); return }
            let length = FrameCodec.length(from: header)
            guard length > 0, length <= FrameCodec.maxFrameLength else { self.cancel(); return }
            self.connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] body, _, _, error in
                guard let self, !self.closed else { return }
                guard error == nil, let body, body.count == length else { self.cancel(); return }
                self.handle(body: body)
                if !self.closed { self.receiveFrame() }
            }
        }
    }

    /// Handles one frame body, keeping the exact bytes for the transcript.
    func handle(body: Data) {
        lastActivity = Date()
        guard let packet = try? WireCoding.decoder().decode(WirePacket.self, from: body) else {
            cancel()
            return
        }
        switch packet.type {
        case .unknown:
            return
        case .hello:
            guard direction == .inbound, sealer == nil, sentHelloBytes == nil,
                  let fields = acceptableHello(packet) else { cancel(); return }
            sendHello(type: .helloAck)
            guard let ack = sentHelloBytes else { cancel(); return }
            beginSession(remote: fields,
                         transcript: HandshakeV2.transcript(helloBytes: body, helloAckBytes: ack))
        case .helloAck:
            guard direction == .outbound, sealer == nil, let hello = sentHelloBytes,
                  let fields = acceptableHello(packet) else { cancel(); return }
            beginSession(remote: fields,
                         transcript: HandshakeV2.transcript(helloBytes: hello, helloAckBytes: body))
        case .sealed:
            guard let sealer, let ciphertext = packet.ciphertext else { cancel(); return }
            let plaintext: Data
            do {
                plaintext = try sealer.open(ciphertext)
            } catch {
                cancel()
                return
            }
            guard let payload = try? WireCoding.decoder().decode(SecurePayload.self, from: plaintext) else {
                // Authenticated but undecodable: skip, keep the session.
                Self.log.info("Skipped an undecodable sealed payload")
                return
            }
            if isEstablished {
                dispatch(payload)
            } else {
                handleReady(payload)
            }
        }
    }

    private func acceptableHello(_ packet: WirePacket) -> HandshakeV2.HelloFields? {
        guard let fields = packet.helloFields,
              fields.proto >= WireProtocol.protocolVersion,
              HandshakeV2.validate(fields),
              fields.peerID != identity.peerID else { return nil }
        if direction == .outbound, let expectedPeerID, expectedPeerID != fields.peerID { return nil }
        return fields
    }

    private func beginSession(remote: HandshakeV2.HelloFields, transcript: Data) {
        guard let keys = try? HandshakeV2.deriveKeys(local: identity, localEphemeral: ephemeral,
                                                     remote: remote,
                                                     isInitiator: direction == .outbound,
                                                     transcript: transcript) else {
            cancel()
            return
        }
        remotePeerID = remote.peerID
        remoteStaticKey = remote.staticKey
        remoteCaps = remote.caps
        self.transcript = transcript
        sealer = Sealer(keys: keys)
        let ready = SecurePayload(kind: .ready, transcript: transcript,
                                  deviceID: identity.deviceID, name: identity.displayName)
        if !sendSealed(ready) { cancel() }
    }

    private func handleReady(_ payload: SecurePayload) {
        guard payload.kind == .ready,
              let transcript, payload.transcript == transcript,
              let deviceID = payload.deviceID, !deviceID.isEmpty,
              deviceID != identity.deviceID,
              let peerID = remotePeerID, let key = remoteStaticKey else {
            cancel()
            return
        }
        remoteDeviceID = deviceID
        remoteName = payload.name ?? ""
        isEstablished = true
        delegate?.peerConnection(self, didBecomeReady: peerID, deviceID: deviceID,
                                 name: remoteName ?? "", publicKey: key,
                                 caps: remoteCaps, transcript: transcript)
    }

    private func dispatch(_ payload: SecurePayload) {
        switch payload.kind {
        case .unknown, .ready:
            return
        case .ping:
            send(SecurePayload(kind: .pong, echo: payload.sentAt))
        case .pong:
            if let echo = payload.echo {
                delegate?.peerConnection(self, didMeasureRoundTrip: max(0, Date().timeIntervalSince1970 - echo))
            }
        default:
            delegate?.peerConnection(self, didReceive: payload)
        }
    }
}

/// Carries a value that is only ever used on one serial queue across a
/// `@Sendable` callback boundary.
struct QueueConfined<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}
