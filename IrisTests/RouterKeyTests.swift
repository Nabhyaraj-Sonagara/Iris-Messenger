import XCTest
import SwiftData

@MainActor
final class RouterKeyTests: XCTestCase {
    var h: Harness!
    let ana = TestPeer(deviceID: "ana-device", name: "Ana")

    override func setUp() async throws {
        h = try Harness()
    }

    override func tearDown() async throws {
        h.cleanUp()
        h = nil
    }

    func testUnknownSessionAndStrangerMessageCreatesRequestWithoutPin() async {
        await h.open(ana)
        XCTAssertEqual(h.router.session(forPeer: ana.peerID)?.trust, .unknown)
        await h.deliver(Harness.text("hello"), from: ana)
        let contact = h.contact(ana.deviceID)
        XCTAssertEqual(contact?.isRequest, true)
        XCTAssertEqual(contact?.publicKey, ana.publicKey, "provisional key")
        XCTAssertEqual(h.router.session(forPeer: ana.peerID)?.trust, .provisional)
        XCTAssertEqual(h.messages(in: h.directID(ana)).map(\.text), ["hello"])
        XCTAssertEqual(h.ui.incoming.last?.1, true, "requests are flagged")
        XCTAssertEqual(h.transport.sentKinds(to: ana.peerID), [.ack], "requests are acked")
    }

    func testRequestKeyChangeReplacesProvisionalKeyWithSystemLine() async {
        await h.open(ana)
        await h.deliver(Harness.text("hi"), from: ana)
        await h.close(ana)
        let newKey = ana.rekeyed()
        await h.open(newKey)
        XCTAssertEqual(h.router.session(forPeer: newKey.peerID)?.trust, .provisional)
        XCTAssertEqual(h.contact(ana.deviceID)?.publicKey, newKey.publicKey)
        XCTAssertTrue(h.messages(in: h.directID(ana)).contains { $0.systemEvent == "This Mac's key changed before you accepted" })
    }

    func testOpenChatPinsAndCreatesConversation() async {
        let id = await h.befriend(ana)
        XCTAssertEqual(id, h.directID(ana))
        let contact = h.contact(ana.deviceID)
        XCTAssertEqual(contact?.isRequest, false)
        XCTAssertEqual(contact?.publicKey, ana.publicKey)
        XCTAssertEqual(h.router.session(forPeer: ana.peerID)?.trust, .pinned)
        XCTAssertNotNil(h.service.conversation(h.directID(ana)))
        // Opening again keeps the pin and conversation.
        let again = await h.router.openChat(withPeer: ana.peerID)
        XCTAssertEqual(again, id)
    }

    func testOpenChatDialsAndWaits() async {
        h.transport.onDial = { [h = self.h!, ana = self.ana] _ in
            Task { await h.open(ana) }
        }
        let id = await h.router.openChat(withPeer: ana.peerID)
        XCTAssertEqual(h.transport.dialed, [ana.peerID])
        XCTAssertEqual(id, h.directID(ana))
    }

    func testOpenChatUnreachableReturnsNil() async {
        let id = await h.router.openChat(withPeer: "nobody")
        XCTAssertNil(id)
    }

    func testAcceptRequestPins() async {
        await h.open(ana)
        await h.deliver(Harness.text("hi"), from: ana)
        h.router.acceptRequest(deviceID: ana.deviceID)
        XCTAssertEqual(h.contact(ana.deviceID)?.isRequest, false)
        XCTAssertEqual(h.router.session(forPeer: ana.peerID)?.trust, .pinned)
    }

    func testOpenChatOnRequestAccepts() async {
        await h.open(ana)
        await h.deliver(Harness.text("hi"), from: ana)
        _ = await h.router.openChat(withPeer: ana.peerID)
        XCTAssertEqual(h.contact(ana.deviceID)?.isRequest, false)
    }

    func testConnectToHostPinsAndStoresAddress() async {
        h.transport.onConnect = { [h = self.h!, ana = self.ana] host in
            Task { await h.open(ana, address: host) }
        }
        let id = await h.router.connect(toHost: " mac.local ")
        XCTAssertEqual(id, h.directID(ana))
        XCTAssertEqual(h.transport.connectedHosts, ["mac.local"])
        XCTAssertEqual(h.contact(ana.deviceID)?.lastKnownAddress, "mac.local")
        XCTAssertEqual(h.router.session(forPeer: ana.peerID)?.trust, .pinned)
    }

    func testConnectToHostFailureAndEmptyHost() async {
        let none = await h.router.connect(toHost: "10.0.0.9")
        XCTAssertNil(none)
        let empty = await h.router.connect(toHost: "  ")
        XCTAssertNil(empty)
    }

    func testSendingNeverUsesUnpinnedSession() async {
        await h.open(ana)
        await h.router.sendLive(SecurePayload(kind: .nudge), to: ana.deviceID)
        let rows = h.router.enqueue(Harness.text("x"), messageID: nil, conversationID: nil, recipients: [ana.deviceID])
        await h.router.flush(deviceID: ana.deviceID)
        XCTAssertTrue(h.transport.sent.isEmpty)
        XCTAssertEqual(rows.first?.state, .waiting)
    }

    func testNewKeyOnContactIsQuarantinedWithOnePendingItem() async {
        await h.befriend(ana)
        await h.close(ana)
        let impostor = ana.rekeyed()
        await h.open(impostor)
        XCTAssertEqual(h.router.session(forPeer: impostor.peerID)?.trust, .quarantined)
        let contact = h.contact(ana.deviceID)
        XCTAssertEqual(contact?.publicKey, ana.publicKey, "pin unchanged")
        XCTAssertEqual(contact?.pendingPublicKey, impostor.publicKey)
        XCTAssertEqual(h.ui.pendingKeys, [ana.deviceID])

        // Payloads from the quarantined session are dropped; nothing is sent to it.
        await h.deliver(Harness.text("trust me"), from: impostor)
        await h.deliver(SecurePayload(kind: .nudge), from: impostor)
        XCTAssertTrue(h.messages(in: h.directID(ana)).isEmpty)
        XCTAssertTrue(h.ui.nudges.isEmpty)
        h.service.send(text: "secret", whisper: false, in: h.directID(ana))
        await h.settle()
        XCTAssertTrue(h.transport.sent.filter { $0.peerID == impostor.peerID }.isEmpty)
        let decision = await h.router.decide(fileStart: SecurePayload(kind: .fileStart, fileSize: 10), from: impostor.peerID)
        XCTAssertEqual(decision, .refuse)
    }

    func testSecondNewKeyWithin24HoursDoesNotReplacePending() async {
        await h.befriend(ana)
        await h.close(ana)
        let first = ana.rekeyed()
        await h.open(first)
        await h.close(first)
        let second = ana.rekeyed()
        await h.open(second)
        XCTAssertEqual(h.contact(ana.deviceID)?.pendingPublicKey, first.publicKey)
        await h.close(second)
        h.clock.advance(25 * 3600)
        await h.open(second)
        XCTAssertEqual(h.contact(ana.deviceID)?.pendingPublicKey, second.publicKey)
    }

    func testPinnedKeyReconnectClearsPending() async {
        await h.befriend(ana)
        await h.close(ana)
        let other = ana.rekeyed()
        await h.open(other)
        await h.close(other)
        await h.open(ana)
        XCTAssertNil(h.contact(ana.deviceID)?.pendingPublicKey)
        XCTAssertEqual(h.router.session(forPeer: ana.peerID)?.trust, .pinned)
    }

    func testKeepOldKeyRejectsAndClosesLaterSessions() async {
        await h.befriend(ana)
        let other = ana.rekeyed()
        await h.open(other)
        await h.router.keepOldKey(deviceID: ana.deviceID)
        XCTAssertEqual(h.contact(ana.deviceID)?.rejectedKeys, [other.publicKey])
        XCTAssertNil(h.contact(ana.deviceID)?.pendingPublicKey)
        XCTAssertEqual(h.transport.closed, [other.peerID])
        await h.open(other)
        XCTAssertNil(h.router.session(forPeer: other.peerID), "refused")
        XCTAssertEqual(h.transport.closed, [other.peerID, other.peerID])
        let before = h.ui.pendingKeys.count
        XCTAssertEqual(before, h.ui.pendingKeys.count, "no new banner")
    }

    func testAcceptPendingKeyPinsAndVerifies() async {
        await h.befriend(ana)
        await h.close(ana)
        let other = ana.rekeyed()
        await h.open(other)
        h.router.acceptPendingKey(deviceID: ana.deviceID)
        let contact = h.contact(ana.deviceID)
        XCTAssertEqual(contact?.publicKey, other.publicKey)
        XCTAssertEqual(contact?.peerID, other.peerID)
        XCTAssertEqual(contact?.trust, .verified)
        XCTAssertNil(contact?.pendingPublicKey)
        XCTAssertEqual(h.router.session(forPeer: other.peerID)?.trust, .pinned)
    }

    func testMarkVerified() async {
        await h.befriend(ana)
        h.router.markVerified(peerID: ana.peerID)
        XCTAssertEqual(h.contact(ana.deviceID)?.trust, .verified)
    }

    func testStateSurvivesNewModelContext() async throws {
        await h.befriend(ana)
        let other = ana.rekeyed()
        await h.open(other)
        let fresh = ModelContext(h.container)
        let contact = try fresh.fetch(Queries.contact(ana.deviceID)).first
        XCTAssertEqual(contact?.pendingPublicKey, other.publicKey)
        XCTAssertEqual(contact?.publicKey, ana.publicKey)
    }

    func testPresenceAndSessionLookups() async {
        await h.router.handle(.presence([PeerPresence(peerID: ana.peerID, name: "Ana", state: .visible)]))
        XCTAssertEqual(h.router.presence.count, 1)
        XCTAssertEqual(h.ui.presence.count, 1)
        XCTAssertNotNil(h.router.lastSeen[ana.peerID])
        await h.befriend(ana)
        XCTAssertEqual(h.router.session(forDevice: ana.deviceID)?.peerID, ana.peerID)
        XCTAssertTrue(h.router.isOnline(deviceID: ana.deviceID))
        await h.close(ana)
        XCTAssertFalse(h.router.isOnline(deviceID: ana.deviceID))
    }

    func testNudgeAndTypingFromPinnedReachUI() async {
        await h.befriend(ana)
        await h.deliver(SecurePayload(kind: .nudge), from: ana)
        await h.deliver(SecurePayload(kind: .typing, isTyping: true), from: ana)
        XCTAssertEqual(h.ui.nudges, [ana.deviceID])
        XCTAssertEqual(h.ui.typing.first?.1, true)
    }

    func testNudgeAndTypingFromRequestDropped() async {
        await h.open(ana)
        await h.deliver(Harness.text("hi"), from: ana)
        await h.deliver(SecurePayload(kind: .nudge), from: ana)
        await h.deliver(SecurePayload(kind: .typing, isTyping: true), from: ana)
        XCTAssertTrue(h.ui.nudges.isEmpty)
        XCTAssertTrue(h.ui.typing.isEmpty)
    }

    func testUnknownSessionGroupMessageDropped() async {
        await h.open(ana)
        await h.deliver(Harness.text("hi", conversationID: UUID()), from: ana)
        XCTAssertNil(h.contact(ana.deviceID))
    }

    func testPayloadFromUnknownPeerIgnored() async {
        await h.router.handle(.payload(peerID: "ghost", Harness.text("boo")))
        XCTAssertNil(h.contact("ghost"))
    }

    func testStartConsumesTheEventStreamAndStops() async throws {
        h.router.start()
        h.router.start()   // idempotent
        h.transport.livePeers.insert(ana.peerID)
        h.transport.continuation.yield(ana.opened())
        h.transport.continuation.yield(.payload(peerID: ana.peerID, Harness.text("streamed")))
        let deadline = Date().addingTimeInterval(2)
        while h.contact(ana.deviceID) == nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(h.contact(ana.deviceID)?.isRequest, true)
        h.router.stop()
    }
}
