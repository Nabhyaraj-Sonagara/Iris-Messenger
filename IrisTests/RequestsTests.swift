import XCTest

@MainActor
final class RequestsTests: XCTestCase {
    var h: Harness!

    override func setUp() async throws { h = try Harness() }
    override func tearDown() async throws { h.cleanUp() }

    func testTruncatesAtLastWholeCharacter() {
        XCTAssertEqual(ConversationService.truncate("hello", maxBytes: 10), "hello")
        XCTAssertEqual(ConversationService.truncate("héllo", maxBytes: 2), "h")
        XCTAssertEqual(ConversationService.truncate("👋👋", maxBytes: 5), "👋")
        let long = String(repeating: "é", count: 3000)
        XCTAssertEqual(ConversationService.truncate(long, maxBytes: 4096).utf8.count, 4096)
    }

    func testRequestTextIsCapped() async {
        let stranger = TestPeer(deviceID: "s")
        await h.open(stranger)
        await h.deliver(Harness.text(String(repeating: "a", count: 5000)), from: stranger)
        XCTAssertEqual(h.messages(in: h.directID(stranger)).first?.text.utf8.count, 4096)
    }

    func testAtMost50MessagesPerRequestOldestFirst() async {
        let stranger = TestPeer(deviceID: "s")
        await h.open(stranger)
        for i in 0..<55 { await h.deliver(Harness.text("m\(i)", lamport: i + 1), from: stranger) }
        let texts = h.messages(in: h.directID(stranger)).map(\.text)
        XCTAssertEqual(texts.count, 50)
        XCTAssertEqual(texts.first, "m5")
        XCTAssertEqual(texts.last, "m54")
    }

    func testAtMost20RequestsOldestDeleted() async {
        var peers: [TestPeer] = []
        for i in 0..<21 {
            let peer = TestPeer(deviceID: "stranger-\(String(format: "%02d", i))")
            peers.append(peer)
            await h.open(peer)
            await h.deliver(Harness.text("hi"), from: peer)
            h.clock.advance(1)
        }
        let requests = h.service.requests()
        XCTAssertEqual(requests.count, 20)
        XCTAssertNil(h.contact(peers[0].deviceID))
        XCTAssertNotNil(h.contact(peers[20].deviceID))
    }

    func testFilesFromRequestsAreRefused() async {
        let stranger = TestPeer(deviceID: "s")
        await h.open(stranger)
        await h.deliver(Harness.text("hi"), from: stranger)
        let decision = await h.router.decide(fileStart: SecurePayload(kind: .fileStart, fileName: "x", fileSize: 10,
                                                                      totalChunks: 1), from: stranger.peerID)
        XCTAssertEqual(decision, .refuse)
    }

    func testRequestsMakeNoSoundOrBadge() async {
        let stranger = TestPeer(deviceID: "s")
        await h.open(stranger)
        await h.deliver(Harness.text("hi"), from: stranger)
        XCTAssertEqual(h.ui.incoming.map(\.1), [true])
    }

    func testAcceptMovesToContactsAndDeclineDeletesEverything() async throws {
        let keep = TestPeer(deviceID: "keep")
        let drop = TestPeer(deviceID: "drop")
        await h.open(keep)
        await h.deliver(Harness.text("hi"), from: keep)
        await h.open(drop)
        await h.deliver(Harness.text("hi"), from: drop)
        h.router.acceptRequest(deviceID: keep.deviceID)
        XCTAssertEqual(h.contact(keep.deviceID)?.isRequest, false)
        let request = try XCTUnwrap(h.contact(drop.deviceID))
        h.service.decline(request)
        XCTAssertNil(h.contact(drop.deviceID))
        XCTAssertNil(h.service.conversation(h.directID(drop)))
        XCTAssertTrue(h.messages(in: h.directID(drop)).isEmpty)
        XCTAssertEqual(h.service.requests().count, 0)
    }
}
