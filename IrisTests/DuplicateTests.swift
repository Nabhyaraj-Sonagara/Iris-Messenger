import XCTest

@MainActor
final class DuplicateTests: XCTestCase {
    var h: Harness!
    let ana = TestPeer(deviceID: "ana-device", name: "Ana")
    let ben = TestPeer(deviceID: "ben-device", name: "Ben")

    override func setUp() async throws {
        h = try Harness()
        await h.befriend(ana)
        await h.befriend(ben)
        h.transport.sent = []
    }

    override func tearDown() async throws { h.cleanUp() }

    func testRepeatedMessageDroppedAndReacked() async {
        let id = UUID()
        await h.deliver(Harness.text("first", id: id), from: ana)
        await h.deliver(Harness.text("changed", id: id), from: ana)
        let messages = h.messages(in: h.directID(ana))
        XCTAssertEqual(messages.map(\.text), ["first"], "never overwritten")
        XCTAssertEqual(h.transport.sentKinds(to: ana.peerID), [.ack, .ack])
    }

    func testSameIDFromAnotherSenderDropped() async {
        let id = UUID()
        await h.deliver(Harness.text("from ana", id: id), from: ana)
        await h.deliver(Harness.text("from ben", id: id), from: ben)
        XCTAssertTrue(h.messages(in: h.directID(ben)).isEmpty)
        XCTAssertEqual(h.transport.sentKinds(to: ben.peerID), [], "not acked")
    }

    func testLamportMaxOnDirectReceive() async {
        await h.deliver(Harness.text("a", lamport: 7), from: ana)
        XCTAssertEqual(h.service.conversation(h.directID(ana))?.lamport, 7)
        await h.deliver(Harness.text("b", lamport: 3), from: ana)
        XCTAssertEqual(h.service.conversation(h.directID(ana))?.lamport, 7)
        let sent = h.service.send(text: "c", whisper: false, in: h.directID(ana))
        XCTAssertEqual(sent?.lamport, 8)
    }

    func testPeerWithoutAckCapabilityIsNotAcked() async {
        var old = TestPeer(deviceID: "old-device", name: "Old")
        old.caps = []
        await h.befriend(old)
        await h.deliver(Harness.text("hi"), from: old)
        XCTAssertEqual(h.messages(in: h.directID(old)).count, 1)
        XCTAssertTrue(h.transport.sentKinds(to: old.peerID).isEmpty)
    }
}
