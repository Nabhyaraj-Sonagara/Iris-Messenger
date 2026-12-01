import XCTest
import CryptoKit

final class SafetyCodeTests: XCTestCase {
    /// SHA-256 of the committed SafetyCodeAlphabet.json. Changing the
    /// alphabet changes every safety code, so this must never change.
    static let expectedAlphabetSHA256 = "2462268ab0d112f957abc85e080541abc1cd1c9d2fceb000861cf9873455e5ba"

    let peerA = String(repeating: "a", count: 32)
    let peerB = String(repeating: "b", count: 32)
    let transcript = Data(repeating: 9, count: 32)
    let now = Date(timeIntervalSince1970: 1_000)

    func testAlphabetHas256UniqueEntriesAndFixedHash() throws {
        XCTAssertEqual(SafetyCode.alphabet.count, 256, "Safety codes unavailable in this build")
        XCTAssertEqual(Set(SafetyCode.alphabet).count, 256)
        let url = try XCTUnwrap(Bundle(for: BundleToken.self).url(forResource: "SafetyCodeAlphabet", withExtension: "json"))
        let hash = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hash, Self.expectedAlphabetSHA256)
    }

    func testMissingAlphabetIsEmpty() {
        XCTAssertEqual(SafetyCode.loadAlphabet(bundle: Bundle(for: XCTestCase.self)), [])
        XCTAssertEqual(SafetyCode.code(peerA: peerA, peerB: peerB, transcript: transcript,
                                       nonceA: Data(), nonceB: Data(), alphabet: []), [])
    }

    func testCodeIsSymmetricInPeerOrder() {
        let alphabet = (0..<256).map { String($0) }
        let a = SafetyCode.code(peerA: peerA, peerB: peerB, transcript: transcript,
                                nonceA: Data(repeating: 1, count: 32), nonceB: Data(repeating: 2, count: 32),
                                alphabet: alphabet)
        let b = SafetyCode.code(peerA: peerB, peerB: peerA, transcript: transcript,
                                nonceA: Data(repeating: 1, count: 32), nonceB: Data(repeating: 2, count: 32),
                                alphabet: alphabet)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.count, 4)
    }

    func testChangedTranscriptOrNonceChangesDigest() {
        let base = SafetyCode.digest(peerA: peerA, peerB: peerB, transcript: transcript,
                                     nonceA: Data(repeating: 1, count: 32), nonceB: Data(repeating: 2, count: 32))
        XCTAssertNotEqual(base, SafetyCode.digest(peerA: peerA, peerB: peerB, transcript: Data(repeating: 8, count: 32),
                                                  nonceA: Data(repeating: 1, count: 32), nonceB: Data(repeating: 2, count: 32)))
        XCTAssertNotEqual(base, SafetyCode.digest(peerA: peerA, peerB: peerB, transcript: transcript,
                                                  nonceA: Data(repeating: 3, count: 32), nonceB: Data(repeating: 2, count: 32)))
        XCTAssertNotEqual(base, SafetyCode.digest(peerA: peerA, peerB: peerB, transcript: transcript,
                                                  nonceA: Data(repeating: 1, count: 32), nonceB: Data(repeating: 4, count: 32)))
    }

    private func pair() -> (VerifySession, VerifySession) {
        (VerifySession(localPeerID: peerA, remotePeerID: peerB, transcript: transcript, now: now, randomBytes: Data.random),
         VerifySession(localPeerID: peerB, remotePeerID: peerA, transcript: transcript, now: now, randomBytes: Data.random))
    }

    func testFullExchangeBothSidesAgree() throws {
        var (a, b) = pair()
        let commit = a.start(now: now)
        XCTAssertEqual(commit.kind, .verifyCommit)
        XCTAssertEqual(a.state, .committed)
        let nonce = try XCTUnwrap(b.receive(commit, now: now))
        XCTAssertEqual(nonce.kind, .verifyNonce)
        XCTAssertEqual(b.state, .awaitingReveal)
        let reveal = try XCTUnwrap(a.receive(nonce, now: now))
        XCTAssertEqual(reveal.kind, .verifyReveal)
        XCTAssertNil(b.receive(reveal, now: now))
        XCTAssertEqual(a.state, .done)
        XCTAssertEqual(b.state, .done)
        XCTAssertEqual(a.code, b.code)
        if SafetyCode.isAvailable { XCTAssertEqual(a.code?.count, 4) }
    }

    func testRevealMismatchFails() throws {
        var (a, b) = pair()
        let commit = a.start(now: now)
        _ = try XCTUnwrap(b.receive(commit, now: now))
        let forged = SecurePayload(kind: .verifyReveal, nonce: Data(repeating: 0, count: 32))
        XCTAssertNil(b.receive(forged, now: now))
        XCTAssertEqual(b.state, .failed(.mismatch))
        XCTAssertNil(b.code)
    }

    func testMalformedCommitFails() {
        var (_, b) = pair()
        XCTAssertNil(b.receive(SecurePayload(kind: .verifyCommit, commit: Data([1])), now: now))
        XCTAssertEqual(b.state, .failed(.mismatch))
    }

    func testTimeoutAfter60Seconds() {
        var (a, _) = pair()
        _ = a.start(now: now)
        a.tick(now: now.addingTimeInterval(59))
        XCTAssertEqual(a.state, .committed)
        a.tick(now: now.addingTimeInterval(60))
        XCTAssertEqual(a.state, .failed(.timeout))
        a.tick(now: now.addingTimeInterval(120))
        XCTAssertEqual(a.state, .failed(.timeout))
    }

    func testIdleNeverTimesOut() {
        var (a, _) = pair()
        a.tick(now: now.addingTimeInterval(600))
        XCTAssertEqual(a.state, .idle)
    }

    func testSimultaneousCommitLowerPeerIDStaysCommitter() throws {
        var (a, b) = pair() // a has the lower peer ID
        let commitA = a.start(now: now)
        let commitB = b.start(now: now)
        XCTAssertNil(a.receive(commitB, now: now), "lower peer keeps its commit")
        XCTAssertTrue(a.isCommitter)
        let nonce = try XCTUnwrap(b.receive(commitA, now: now))
        XCTAssertFalse(b.isCommitter)
        let reveal = try XCTUnwrap(a.receive(nonce, now: now))
        _ = b.receive(reveal, now: now)
        XCTAssertEqual(a.state, .done)
        XCTAssertEqual(b.state, .done)
        XCTAssertEqual(a.code, b.code)
    }

    func testDisconnectAndUnexpectedPayloads() {
        var (a, b) = pair()
        XCTAssertNil(b.receive(SecurePayload(kind: .verifyNonce, nonce: Data(repeating: 1, count: 32)), now: now))
        XCTAssertNil(b.receive(SecurePayload(kind: .verifyReveal, nonce: Data(repeating: 1, count: 32)), now: now))
        XCTAssertNil(b.receive(SecurePayload(kind: .message), now: now))
        _ = a.start(now: now)
        a.disconnect()
        XCTAssertEqual(a.state, .failed(.disconnected))
        a.disconnect()
        XCTAssertEqual(a.state, .failed(.disconnected))
    }

    func testNewCommitAfterFinishedRunRestarts() throws {
        var (a, b) = pair()
        _ = a.start(now: now)
        a.disconnect()
        let commit = b.start(now: now)
        XCTAssertNotNil(a.receive(commit, now: now))
        XCTAssertEqual(a.state, .awaitingReveal)
        XCTAssertFalse(a.isCommitter)
    }

    func testSystemRandomBytesLength() {
        XCTAssertEqual(VerifySession.systemRandomBytes(32).count, 32)
    }
}
