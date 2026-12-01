import XCTest

/// Two routers wired through their fake transports.
@MainActor
final class VerifyFlowTests: XCTestCase {
    var a: Harness!
    var b: Harness!
    var peerA: TestPeer!
    var peerB: TestPeer!

    override func setUp() async throws {
        a = try Harness(deviceID: "device-a", name: "A")
        b = try Harness(deviceID: "device-b", name: "B")
        peerA = TestPeer(identity: a.identity)
        peerB = TestPeer(identity: b.identity)
    }

    override func tearDown() async throws {
        a.cleanUp(); b.cleanUp()
    }

    /// Delivers everything each side sent to the other until quiet.
    private func pump() async {
        for _ in 0..<10 {
            let fromA = a.transport.sent; a.transport.sent = []
            let fromB = b.transport.sent; b.transport.sent = []
            if fromA.isEmpty && fromB.isEmpty { return }
            for item in fromA { await b.deliver(item.payload, from: peerA) }
            for item in fromB { await a.deliver(item.payload, from: peerB) }
        }
    }

    private func connect() async {
        await a.open(peerB)
        await b.open(peerA)
    }

    func testVerifyCrossesProvisionalAndUnknownSessions() async throws {
        try XCTSkipUnless(SafetyCode.isAvailable)
        await connect()
        await a.router.startVerify(peerID: peerB.peerID)
        await pump()
        XCTAssertEqual(a.router.verifications[peerB.peerID], .done)
        XCTAssertEqual(b.router.verifications[peerA.peerID], .done)
        XCTAssertEqual(a.router.codes[peerB.peerID], b.router.codes[peerA.peerID])
        XCTAssertEqual(a.router.codes[peerB.peerID]?.count, 4)
        XCTAssertEqual(b.ui.verifyRequests, [peerA.peerID])
    }

    func testVerifyCrossesQuarantinedSession() async throws {
        try XCTSkipUnless(SafetyCode.isAvailable)
        // A knows "device-b" under an old key: B's real key is a pending key.
        let oldB = TestPeer(deviceID: "device-b", name: "B")
        await a.befriend(oldB)
        await a.close(oldB)
        await connect()
        XCTAssertEqual(a.router.session(forPeer: peerB.peerID)?.trust, .quarantined)
        await b.router.startVerify(peerID: peerA.peerID)
        await pump()
        XCTAssertEqual(a.router.verifications[peerB.peerID], .done)
        XCTAssertEqual(a.router.codes[peerB.peerID], b.router.codes[peerA.peerID])
    }

    func testHigherPeerIDStartingFirstStillCompletes() async throws {
        try XCTSkipUnless(SafetyCode.isAvailable)
        await connect()
        let (high, highPeer) = a.identity.peerID > b.identity.peerID ? (a!, peerB!) : (b!, peerA!)
        await high.router.startVerify(peerID: highPeer.peerID)
        await pump()
        XCTAssertEqual(a.router.verifications[peerB.peerID], .done)
        XCTAssertEqual(b.router.verifications[peerA.peerID], .done)
    }

    func testSimultaneousCommitsResolve() async throws {
        try XCTSkipUnless(SafetyCode.isAvailable)
        await connect()
        await a.router.startVerify(peerID: peerB.peerID)
        await b.router.startVerify(peerID: peerA.peerID)
        await pump()
        XCTAssertEqual(a.router.verifications[peerB.peerID], .done)
        XCTAssertEqual(a.router.codes[peerB.peerID], b.router.codes[peerA.peerID])
    }

    func testTimeoutAfter60SecondsOfInjectedTime() async throws {
        try XCTSkipUnless(SafetyCode.isAvailable)
        await connect()
        await a.router.startVerify(peerID: peerB.peerID)
        a.clock.advance(61)
        a.router.verifyTick()
        XCTAssertEqual(a.router.verifications[peerB.peerID], .failed(.timeout))
        a.router.cancelVerify(peerID: peerB.peerID)
        XCTAssertNil(a.router.verifications[peerB.peerID])
    }

    func testDisconnectFailsRun() async throws {
        try XCTSkipUnless(SafetyCode.isAvailable)
        await connect()
        await a.router.startVerify(peerID: peerB.peerID)
        await a.close(peerB)
        XCTAssertEqual(a.router.verifications[peerB.peerID], .failed(.disconnected))
    }

    func testPeerWithoutVerifyCapability() async {
        var old = peerB!
        old.caps = ["ack"]
        await a.open(old)
        await a.router.startVerify(peerID: old.peerID)
        XCTAssertNil(a.router.verifications[old.peerID])
        await a.deliver(SecurePayload(kind: .verifyNonce, nonce: Data(repeating: 1, count: 32)), from: old)
        XCTAssertNil(a.router.verifications[old.peerID])
    }
}

extension TestPeer {
    init(identity: Identity) {
        self.init(deviceID: identity.deviceID, name: identity.displayName, key: identity.privateKey)
    }
}
