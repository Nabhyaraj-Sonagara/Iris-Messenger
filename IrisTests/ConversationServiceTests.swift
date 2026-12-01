import XCTest

@MainActor
final class ConversationServiceTests: XCTestCase {
    var h: Harness!
    let ana = TestPeer(deviceID: "ana-device", name: "Ana")

    override func setUp() async throws {
        h = try Harness()
        await h.befriend(ana)
        h.transport.sent = []
    }

    override func tearDown() async throws { h.cleanUp() }

    private func tempFile(_ name: String, bytes: Int) throws -> URL {
        let dir = h.paths.base.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    func testSendQueuedSentDelivered() async throws {
        await h.close(ana)
        let message = try XCTUnwrap(h.service.send(text: " hi ", whisper: true, in: h.directID(ana)))
        await h.settle()
        XCTAssertEqual(message.text, "hi")
        XCTAssertEqual(message.status, .queued)
        await h.open(ana)
        XCTAssertEqual(message.status, .sent)
        XCTAssertEqual(h.transport.sent.last?.payload.isWhisper, true)
        XCTAssertNil(h.transport.sent.last?.payload.conversationID, "direct messages carry no conversation ID")
        await h.deliver(SecurePayload(kind: .ack, id: message.id), from: ana)
        XCTAssertEqual(message.status, .delivered)
    }

    func testSendFailsAfterSevenDays() async throws {
        await h.close(ana)
        let message = try XCTUnwrap(h.service.send(text: "hi", whisper: false, in: h.directID(ana)))
        h.clock.advance(7 * 24 * 3600 + 1)
        h.router.expireRows()
        XCTAssertEqual(message.status, .failed)
    }

    func testEmptyTextNotSent() {
        XCTAssertNil(h.service.send(text: "   ", whisper: false, in: h.directID(ana)))
        XCTAssertNil(h.service.send(text: "x", whisper: false, in: UUID()))
    }

    func testSendFileRejectsFolderOversizeAndEmpty() async throws {
        let folder = h.paths.base.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let none = await h.service.sendFile(url: folder, in: h.directID(ana))
        XCTAssertNil(none)
        XCTAssertEqual(h.ui.errors.last, "Folders can't be sent — compress \"folder\" first.")

        let empty = try tempFile("empty.txt", bytes: 0)
        _ = await h.service.sendFile(url: empty, in: h.directID(ana))
        XCTAssertEqual(h.ui.errors.last, "Couldn't read \"empty.txt\".")

        XCTAssertEqual(ConversationService.check(try tempFile("big.bin", bytes: 2048), limit: 1024), .tooLarge)
        let missing = h.paths.base.appendingPathComponent("missing.bin")
        XCTAssertEqual(ConversationService.check(missing, limit: 1024), .unreadable)
    }

    func testSendFileCopiesAndDelivers() async throws {
        let url = try tempFile("photo.png", bytes: 300)
        let sentFile = await h.service.sendFile(url: url, in: h.directID(ana))
        let message = try XCTUnwrap(sentFile)
        await h.settle()
        XCTAssertEqual(message.attachmentSize, 300)
        XCTAssertNotNil(message.attachmentFile)
        XCTAssertTrue(FileManager.default.fileExists(atPath: h.attachments.url(for: message.attachmentFile!).path))
        XCTAssertEqual(h.transport.files.map(\.id), [message.id])
        XCTAssertEqual(message.status, .delivered)
    }

    func testRefusedFileIsMarkedRefusedAndNeverResent() async throws {
        h.transport.fileResult = .refused
        let url = try tempFile("doc.pdf", bytes: 10)
        let sentFile = await h.service.sendFile(url: url, in: h.directID(ana))
        let message = try XCTUnwrap(sentFile)
        await h.settle()
        XCTAssertEqual(message.status, .refused)
        XCTAssertEqual(h.rows().first?.state, .cancelled)
        await h.close(ana)
        await h.open(ana)
        XCTAssertEqual(h.transport.files.count, 1)
    }

    func testNudgeAndTypingAreLiveOnly() async {
        await h.service.sendNudge(in: h.directID(ana))
        await h.service.typingChanged("h", in: h.directID(ana))
        await h.service.typingChanged("he", in: h.directID(ana))   // throttled
        await h.service.typingChanged("", in: h.directID(ana))
        await h.service.typingChanged("", in: h.directID(ana))     // already stopped
        XCTAssertEqual(h.transport.sentKinds(to: ana.peerID), [.nudge, .typing, .typing])
        XCTAssertTrue(h.rows().isEmpty)
        await h.close(ana)
        await h.service.sendNudge(in: h.directID(ana))
        XCTAssertEqual(h.transport.sent.count, 3, "dropped without a session")
    }

    func testIncomingFileLifecycle() async throws {
        let id = UUID()
        let start = SecurePayload(kind: .fileStart, id: id, fileName: "../x.png", fileSize: 10, totalChunks: 1)
        let decision = await h.router.decide(fileStart: start, from: ana.peerID)
        XCTAssertEqual(decision, .accept(maxBytes: FileTransferConfig.maxFileBytes))
        let message = try XCTUnwrap(h.message(id))
        XCTAssertEqual(message.status, .receiving)
        XCTAssertEqual(message.attachmentName, "_x.png")
        await h.router.handle(.fileProgress(id: id, fraction: 0.5))
        let file = h.paths.base.appendingPathComponent("done.png")
        await h.router.handle(.fileComplete(peerID: ana.peerID, id: id, url: file))
        XCTAssertEqual(message.status, .delivered)
        XCTAssertEqual(message.attachmentFile, "done.png")
        let again = await h.router.decide(fileStart: start, from: ana.peerID)
        XCTAssertEqual(again, .alreadyHave)
    }

    func testIncomingFileFailure() async throws {
        let id = UUID()
        _ = await h.router.decide(fileStart: SecurePayload(kind: .fileStart, id: id, fileName: "a", fileSize: 5,
                                                           totalChunks: 1), from: ana.peerID)
        await h.router.handle(.fileFailed(id: id))
        XCTAssertEqual(h.message(id)?.status, .failed)
        // A resend of a failed transfer is accepted again.
        let retry = await h.router.decide(fileStart: SecurePayload(kind: .fileStart, id: id, fileName: "a", fileSize: 5,
                                                                   totalChunks: 1), from: ana.peerID)
        XCTAssertEqual(retry, .accept(maxBytes: FileTransferConfig.maxFileBytes))
        XCTAssertEqual(h.message(id)?.status, .receiving)
    }

    func testDeleteContactRemovesConversationMessagesFilesAndRows() async throws {
        let url = try tempFile("a.txt", bytes: 5)
        await h.close(ana)
        let sentFile = await h.service.sendFile(url: url, in: h.directID(ana))
        let message = try XCTUnwrap(sentFile)
        let stored = h.attachments.url(for: message.attachmentFile!)
        let contact = try XCTUnwrap(h.contact(ana.deviceID))
        h.service.delete(contact)
        XCTAssertNil(h.contact(ana.deviceID))
        XCTAssertNil(h.service.conversation(h.directID(ana)))
        XCTAssertTrue(h.messages(in: h.directID(ana)).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stored.path))
        XCTAssertTrue(h.rows().isEmpty)
    }

    func testRenameAndTitles() throws {
        let contact = try XCTUnwrap(h.contact(ana.deviceID))
        h.service.rename(contact, to: "  Ana B ")
        XCTAssertEqual(contact.alias, "Ana B")
        let direct = try XCTUnwrap(h.service.conversation(h.directID(ana)))
        XCTAssertEqual(h.service.title(of: direct), "Ana B")
        XCTAssertEqual(h.service.peerDeviceID(of: direct), ana.deviceID)
        XCTAssertEqual(h.service.displayName(for: h.identity.deviceID), "You")
        XCTAssertEqual(h.service.displayName(for: "nobody"), "Unnamed Mac")
        h.service.rename(contact, to: " ")
        XCTAssertNil(contact.alias)
    }
}
