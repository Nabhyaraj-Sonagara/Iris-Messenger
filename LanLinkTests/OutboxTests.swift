import XCTest
import SwiftData

@MainActor
final class OutboxTests: XCTestCase {
    var h: Harness!
    let ana = TestPeer(deviceID: "ana-device", name: "Ana")

    override func setUp() async throws {
        h = try Harness()
        await h.befriend(ana)
        await h.close(ana)
        h.transport.sent = []
    }

    override func tearDown() async throws { h.cleanUp() }

    func testQueuedOfflineSentAndAckedOnReconnect() async throws {
        let message = try XCTUnwrap(h.service.send(text: "hi", whisper: false, in: h.directID(ana)))
        await h.settle()
        XCTAssertEqual(h.rows().map(\.state), [.waiting])
        XCTAssertEqual(message.status, .queued)
        await h.open(ana)
        XCTAssertEqual(h.rows().map(\.state), [.sent])
        XCTAssertEqual(h.rows().first?.attempts, 1)
        await h.deliver(SecurePayload(kind: .ack, id: message.id), from: ana)
        XCTAssertEqual(h.rows().map(\.state), [.acked])
        XCTAssertEqual(message.status, .delivered)
    }

    func testRowSurvivesNewContextAndIsRebuiltFromPayload() async throws {
        _ = h.service.send(text: "persisted", whisper: true, in: h.directID(ana))
        await h.settle()
        let fresh = ModelContext(h.container)
        let rows = try fresh.fetch(Queries.allOutbox())
        XCTAssertEqual(rows.count, 1)
        let payload = try XCTUnwrap(rows.first?.decodedPayload)
        XCTAssertEqual(payload.text, "persisted")
        XCTAssertTrue(payload.isWhisper)
    }

    func testSentWithoutAckIsResentNextSession() async throws {
        _ = h.service.send(text: "hi", whisper: false, in: h.directID(ana))
        await h.open(ana)
        await h.close(ana)
        await h.open(ana)
        XCTAssertEqual(h.transport.sentKinds(to: ana.peerID).filter { $0 == .message }.count, 2)
        XCTAssertEqual(h.rows().first?.attempts, 2)
    }

    func testAckFromNonRecipientIgnored() async throws {
        let ben = TestPeer(deviceID: "ben-device", name: "Ben")
        await h.befriend(ben)
        let message = try XCTUnwrap(h.service.send(text: "hi", whisper: false, in: h.directID(ana)))
        await h.open(ana)
        await h.deliver(SecurePayload(kind: .ack, id: message.id), from: ben)
        XCTAssertEqual(h.rows().map(\.state), [.sent])
        XCTAssertEqual(message.status, .sent)
    }

    func testSevenDayExpiryInFlushAndTimer() async throws {
        let message = try XCTUnwrap(h.service.send(text: "old", whisper: false, in: h.directID(ana)))
        h.clock.advance(8 * 24 * 3600)
        await h.open(ana)
        XCTAssertEqual(h.rows().map(\.state), [.expired])
        XCTAssertEqual(message.status, .failed)
        XCTAssertTrue(h.transport.sent.filter { $0.payload.kind == .message }.isEmpty)
    }

    func testNeedsUpdateWhenPeerLacksCapability() async throws {
        var old = ana
        old.caps = []
        let group = try h.service.createGroup(title: "G", members: [ana.deviceID])
        _ = group
        await h.open(old)
        XCTAssertEqual(h.rows().first?.state, .needsUpdate)
        let summary = h.router.deliverySummary(for: h.rows().first!.messageID!)
        XCTAssertEqual(summary.needsUpdate, ["Ana"])
        await h.close(old)
        await h.open(ana)
        await h.waitForFlush()
        XCTAssertEqual(h.rows().first?.state, .sent, "re-checked on the next session")
    }

    func testRefusedFileCancelledAndNeverResent() async throws {
        h.transport.fileResult = .refused
        let src = h.paths.base.appendingPathComponent("x.txt")
        try FileManager.default.createDirectory(at: h.paths.base, withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: src)
        let sentFile = await h.service.sendFile(url: src, in: h.directID(ana))
        let message = try XCTUnwrap(sentFile)
        await h.open(ana)
        XCTAssertEqual(h.rows().first?.state, .cancelled)
        XCTAssertEqual(message.status, .refused)
        await h.close(ana)
        await h.open(ana)
        XCTAssertEqual(h.transport.files.count, 1)
    }

    func testFailedFileStaysWaiting() async throws {
        h.transport.fileResult = .failed
        let src = h.paths.base.appendingPathComponent("y.txt")
        try FileManager.default.createDirectory(at: h.paths.base, withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: src)
        let sentFile = await h.service.sendFile(url: src, in: h.directID(ana))
        let message = try XCTUnwrap(sentFile)
        await h.open(ana)
        XCTAssertEqual(h.rows().first?.state, .waiting)
        XCTAssertEqual(message.status, .queued)
        h.transport.fileResult = .alreadyHad
        await h.close(ana)
        await h.open(ana)
        XCTAssertEqual(message.status, .delivered)
    }

    func testReconnectWithinThirtySecondsByBonjour() async throws {
        _ = h.service.send(text: "hi", whisper: false, in: h.directID(ana))
        await h.settle()
        await h.router.handle(.presence([PeerPresence(peerID: ana.peerID, name: "Ana", state: .visible)]))
        h.transport.onDial = { [h = self.h!, ana = self.ana] _ in Task { await h.open(ana) } }
        h.clock.advance(30)
        await h.router.reconnectTick()
        try await Task.sleep(for: .milliseconds(200))
        await h.settle()
        XCTAssertEqual(h.transport.dialed, [ana.peerID])
        XCTAssertEqual(h.rows().first?.state, .sent)
    }

    func testReconnectWithinThirtySecondsByLastKnownAddress() async throws {
        h.contact(ana.deviceID)?.lastKnownAddress = "10.0.0.5"
        _ = h.service.send(text: "hi", whisper: false, in: h.directID(ana))
        await h.settle()
        h.transport.onConnect = { [h = self.h!, ana = self.ana] host in Task { await h.open(ana, address: host) } }
        await h.router.reconnectTick()
        try await Task.sleep(for: .milliseconds(200))
        await h.settle()
        XCTAssertEqual(h.transport.connectedHosts, ["10.0.0.5"])
        XCTAssertEqual(h.rows().first?.state, .sent)
        XCTAssertEqual(h.contact(ana.deviceID)?.lastKnownAddress, "10.0.0.5")
    }

    func testRowsNeverGoToPendingKey() async throws {
        _ = h.service.send(text: "hi", whisper: false, in: h.directID(ana))
        let other = ana.rekeyed()
        await h.open(other)
        XCTAssertTrue(h.transport.sent.isEmpty)
        XCTAssertEqual(h.rows().first?.state, .waiting)
        await h.open(ana)
        XCTAssertEqual(h.rows().first?.state, .sent)
    }

    func testSendEntryPointQueues() async throws {
        let ok = await h.router.send(Harness.text("x"), to: ana.deviceID)
        XCTAssertTrue(ok)
        XCTAssertEqual(h.rows().count, 1)
        XCTAssertEqual(MessageRouter.outboxKind(for: .roster), .roster)
        XCTAssertEqual(MessageRouter.outboxKind(for: .leave), .leave)
        XCTAssertEqual(MessageRouter.outboxKind(for: .fileStart), .file)
    }

    func testUndecodableRowIsCancelled() async throws {
        let row = OutboxItem(messageID: nil, conversationID: nil, recipientID: ana.deviceID, kind: .message,
                             payload: Data("junk".utf8), now: h.clock.now)
        h.context.insert(row)
        await h.open(ana)
        XCTAssertEqual(row.state, .cancelled)
    }
}
