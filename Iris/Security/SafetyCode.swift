import Foundation
import CryptoKit

/// Anchor class so `Bundle(for:)` finds resources both in the app bundle
/// and in the hostless test bundle.
final class BundleToken {}

/// The `/verify` safety code (Technical Plan §2): four emoji from a fixed
/// list of 256, computed over the live session with commit-then-reveal.
enum SafetyCode {
    /// Loaded once from `SafetyCodeAlphabet.json`. Empty if the file is
    /// missing or malformed; `/verify` then shows "Safety codes unavailable
    /// in this build" instead of crashing.
    static let alphabet: [String] = loadAlphabet()

    static var isAvailable: Bool { alphabet.count == 256 }

    static func loadAlphabet(bundle: Bundle = Bundle(for: BundleToken.self)) -> [String] {
        guard let url = bundle.url(forResource: "SafetyCodeAlphabet", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([String].self, from: data),
              list.count == 256 else { return [] }
        return list
    }

    /// SHA-256(sorted peer IDs joined by "|" ‖ transcript ‖ nonceA ‖ nonceB);
    /// the first 4 bytes index the alphabet.
    static func digest(peerA: String, peerB: String, transcript: Data,
                       nonceA: Data, nonceB: Data) -> Data {
        let sorted = [peerA, peerB].sorted()
        var input = Data(sorted[0].utf8)
        input.append(0x7C)
        input.append(Data(sorted[1].utf8))
        input.append(transcript)
        input.append(nonceA)
        input.append(nonceB)
        return Data(SHA256.hash(data: input))
    }

    static func code(peerA: String, peerB: String, transcript: Data,
                     nonceA: Data, nonceB: Data,
                     alphabet: [String] = SafetyCode.alphabet) -> [String] {
        guard alphabet.count == 256 else { return [] }
        let hash = digest(peerA: peerA, peerB: peerB, transcript: transcript,
                          nonceA: nonceA, nonceB: nonceB)
        return hash.prefix(4).map { alphabet[Int($0)] }
    }
}

enum VerifyFailure: Equatable, Sendable {
    case mismatch, timeout, disconnected
}

enum VerifyState: Equatable, Sendable {
    case idle
    /// Committer: `verifyCommit` sent, waiting for the peer's nonce.
    case committed
    /// Responder: `verifyNonce` sent, waiting for the reveal.
    case awaitingReveal
    /// Committer: nonce received and reveal sent (transient; becomes `done`).
    case nonceSent
    case done
    case failed(VerifyFailure)

    var isFinished: Bool {
        switch self {
        case .done, .failed: return true
        default: return false
        }
    }
}

/// One `/verify` run with one peer. A pure value type: no timers, no I/O.
/// The router feeds it payloads and the current time.
struct VerifySession {
    static let timeout: TimeInterval = 60

    let localPeerID: String
    let remotePeerID: String
    let transcript: Data
    private let randomBytes: (Int) -> Data

    private(set) var state: VerifyState = .idle
    private(set) var code: [String]?
    private(set) var isCommitter = false

    private var startedAt: Date?
    private var ownNonce: Data?
    private var peerCommit: Data?
    private var peerNonce: Data?

    init(localPeerID: String, remotePeerID: String, transcript: Data,
         now: Date, randomBytes: @escaping (Int) -> Data) {
        self.localPeerID = localPeerID
        self.remotePeerID = remotePeerID
        self.transcript = transcript
        self.randomBytes = randomBytes
    }

    static func systemRandomBytes(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    /// Starts as committer: returns the `verifyCommit` payload to send.
    mutating func start(now: Date) -> SecurePayload {
        let nonce = randomBytes(32)
        ownNonce = nonce
        isCommitter = true
        state = .committed
        code = nil
        startedAt = startedAt ?? now
        return SecurePayload(kind: .verifyCommit, id: UUID(), commit: Data(SHA256.hash(data: nonce)))
    }

    /// Handles one received `verify*` payload; returns the reply, if any.
    mutating func receive(_ payload: SecurePayload, now: Date) -> SecurePayload? {
        if state.isFinished, payload.kind == .verifyCommit {
            // A fresh run started by the peer after an earlier one ended.
            reset()
        }
        guard !state.isFinished else { return nil }
        startedAt = startedAt ?? now

        switch payload.kind {
        case .verifyCommit:
            guard let commit = payload.commit, commit.count == 32 else { return fail(.mismatch) }
            if state == .committed {
                // Both sides committed at once: the lower peer ID stays committer.
                if localPeerID < remotePeerID { return nil }
                ownNonce = nil
                isCommitter = false
            }
            guard state == .idle || state == .committed else { return nil }
            peerCommit = commit
            isCommitter = false
            let nonce = randomBytes(32)
            ownNonce = nonce
            state = .awaitingReveal
            return SecurePayload(kind: .verifyNonce, id: UUID(), nonce: nonce)

        case .verifyNonce:
            guard isCommitter, state == .committed,
                  let nonce = payload.nonce, nonce.count == 32,
                  let mine = ownNonce else { return nil }
            peerNonce = nonce
            state = .nonceSent
            code = SafetyCode.code(peerA: localPeerID, peerB: remotePeerID,
                                   transcript: transcript, nonceA: mine, nonceB: nonce)
            state = .done
            return SecurePayload(kind: .verifyReveal, id: UUID(), nonce: mine)

        case .verifyReveal:
            guard !isCommitter, state == .awaitingReveal,
                  let reveal = payload.nonce, let commit = peerCommit,
                  let mine = ownNonce else { return nil }
            guard Data(SHA256.hash(data: reveal)) == commit else { return fail(.mismatch) }
            code = SafetyCode.code(peerA: localPeerID, peerB: remotePeerID,
                                   transcript: transcript, nonceA: reveal, nonceB: mine)
            state = .done
            return nil

        default:
            return nil
        }
    }

    /// Applies the 60 s timeout.
    mutating func tick(now: Date) {
        guard !state.isFinished, state != .idle, let startedAt else { return }
        if now.timeIntervalSince(startedAt) >= Self.timeout {
            state = .failed(.timeout)
        }
    }

    mutating func disconnect() {
        guard !state.isFinished else { return }
        state = .failed(.disconnected)
    }

    private mutating func fail(_ failure: VerifyFailure) -> SecurePayload? {
        state = .failed(failure)
        code = nil
        return nil
    }

    private mutating func reset() {
        state = .idle
        code = nil
        isCommitter = false
        startedAt = nil
        ownNonce = nil
        peerCommit = nil
        peerNonce = nil
    }
}
