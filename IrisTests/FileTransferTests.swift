import XCTest

@MainActor
final class FileDecisionTests: XCTestCase {
    var h: Harness!
    let ana = TestPeer(deviceID: "ana-device", name: "Ana")

    override func setUp() async throws { h = try Harness() }
    override func tearDown() async throws { h.cleanUp() }

    private func start(size: Int, group: UUID? = nil) -> SecurePayload {
        SecurePayload(kind: .fileStart, fileName: "f", fileSize: size, totalChunks: 1, conversationID: group)
    }

    func testDecisions() async throws {
        await h.open(ana)
        var decision = await h.router.decide(fileStart: start(size: 10), from: ana.peerID)
        XCTAssertEqual(decision, .refuse, "unknown")
        decision = await h.router.decide(fileStart: start(size: 10), from: "ghost")
        XCTAssertEqual(decision, .refuse)
        _ = await h.router.openChat(withPeer: ana.peerID)
        decision = await h.router.decide(fileStart: start(size: 10), from: ana.peerID)
        XCTAssertEqual(decision, .accept(maxBytes: FileTransferConfig.maxFileBytes))
        decision = await h.router.decide(fileStart: start(size: FileTransferConfig.maxFileBytes + 1), from: ana.peerID)
        XCTAssertEqual(decision, .refuse, "over the limit")
        decision = await h.router.decide(fileStart: start(size: 10, group: UUID()), from: ana.peerID)
        XCTAssertEqual(decision, .refuse, "not a member of that group")
        let group = try h.service.createGroup(title: "G", members: [ana.deviceID])
        decision = await h.router.decide(fileStart: start(size: 10, group: group.id), from: ana.peerID)
        XCTAssertEqual(decision, .accept(maxBytes: FileTransferConfig.groupMaxFileBytes))
        decision = await h.router.decide(fileStart: start(size: FileTransferConfig.groupMaxFileBytes + 1, group: group.id),
                                         from: ana.peerID)
        XCTAssertEqual(decision, .refuse)
    }

    func testSameIDFromAnotherConversationRefused() async throws {
        await h.befriend(ana)
        let mine = try XCTUnwrap(h.service.send(text: "x", whisper: false, in: h.directID(ana)))
        let decision = await h.router.decide(fileStart: SecurePayload(kind: .fileStart, id: mine.id, fileName: "f",
                                                                      fileSize: 1, totalChunks: 1), from: ana.peerID)
        XCTAssertEqual(decision, .refuse)
    }
}

final class FileStreamerTests: XCTestCase {
    let queue = DispatchQueue(label: "streamer-tests")
    var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("FT-\(UUID())", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func file(bytes: Int) throws -> URL {
        let url = dir.appendingPathComponent("src.bin")
        try Data((0..<bytes).map { UInt8($0 % 251) }).write(to: url)
        return url
    }

    /// Runs a streamer on the queue; `script` reacts to each sent payload.
    /// Sends complete synchronously, so everything stays on the queue.
    private func run(bytes: Int, replyTimeout: TimeInterval = 5,
                     script: @escaping (SecurePayload, FileStreamer) -> Void) throws -> (FileSendResult, [SecurePayload]) {
        let url = try file(bytes: bytes)
        let done = expectation(description: "done")
        let box = StreamerBox()
        queue.sync {
            let streamer = FileStreamer(id: UUID(), peerID: "p", url: url, name: "src.bin",
                                        template: SecurePayload(kind: .fileStart), queue: queue,
                                        replyTimeout: replyTimeout, ackTimeout: 0.3,
                                        sendPayload: { payload, processed in
                                            box.sent.append(payload)
                                            processed?(true)
                                            if let streamer = box.streamer { script(payload, streamer) }
                                            return true
                                        },
                                        completion: { box.result = $0; done.fulfill() })
            box.streamer = streamer
            streamer.start()
        }
        wait(for: [done], timeout: 10)
        return queue.sync { (box.result, box.sent) }
    }

    func testNoChunkBeforeAcceptThenStreamsAndDelivers() throws {
        let size = FileTransferConfig.chunkSize * 2 + 10
        let (result, sent) = try run(bytes: size) { payload, streamer in
            if payload.kind == .fileStart { streamer.handleReply(.accept) }
            if payload.kind == .fileChunk, payload.chunkIndex == 2 { streamer.handleAck() }
        }
        XCTAssertEqual(result, .delivered)
        XCTAssertEqual(sent.first?.kind, .fileStart)
        XCTAssertEqual(sent.first?.totalChunks, 3)
        XCTAssertEqual(sent.first?.fileSize, size)
        XCTAssertEqual(sent.filter { $0.kind == .fileChunk }.map(\.chunkIndex), [0, 1, 2])
        XCTAssertEqual(sent.compactMap(\.chunk).reduce(0) { $0 + $1.count }, size)
    }

    func testRefuseAndAlreadyHaveStop() throws {
        let (refused, sentRefused) = try run(bytes: 10) { payload, streamer in
            if payload.kind == .fileStart { streamer.handleReply(.refuse) }
        }
        XCTAssertEqual(refused, .refused)
        XCTAssertEqual(sentRefused.map(\.kind), [.fileStart])
        let (had, sentHad) = try run(bytes: 10) { payload, streamer in
            if payload.kind == .fileStart { streamer.handleReply(.alreadyHave) }
        }
        XCTAssertEqual(had, .alreadyHad)
        XCTAssertEqual(sentHad.map(\.kind), [.fileStart])
    }

    func testFailsWithoutReply() throws {
        let (result, sent) = try run(bytes: 10, replyTimeout: 0.2) { _, _ in }
        XCTAssertEqual(result, .failed)
        XCTAssertEqual(sent.map(\.kind), [.fileStart])
    }

    func testFailsWithoutAckAndOnClose() throws {
        let (noAck, _) = try run(bytes: 10) { payload, streamer in
            if payload.kind == .fileStart { streamer.handleReply(.accept) }
        }
        XCTAssertEqual(noAck, .failed)
        let (closed, _) = try run(bytes: 10) { payload, streamer in
            if payload.kind == .fileStart { streamer.connectionClosed() }
        }
        XCTAssertEqual(closed, .failed)
    }

    func testMissingFileFails() {
        let done = expectation(description: "done")
        queue.sync {
            let streamer = FileStreamer(id: UUID(), peerID: "p", url: dir.appendingPathComponent("nope"), name: "n",
                                        template: SecurePayload(kind: .fileStart), queue: queue,
                                        sendPayload: { _, _ in true },
                                        completion: { XCTAssertEqual($0, .failed); done.fulfill() })
            streamer.start()
        }
        wait(for: [done], timeout: 2)
    }
}

final class StreamerBox: @unchecked Sendable {
    var sent: [SecurePayload] = []
    var result: FileSendResult = .failed
    var streamer: FileStreamer?
}

final class FileAssemblerTests: XCTestCase {
    var store: AttachmentStore!
    var base: URL!

    override func setUp() {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("FA-\(UUID())", isDirectory: true)
        store = AttachmentStore(paths: AppPaths(base: base))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: base) }

    private func start(size: Int, chunks: Int, id: UUID = UUID()) -> SecurePayload {
        SecurePayload(kind: .fileStart, id: id, fileName: "a/b.txt", fileSize: size, totalChunks: chunks)
    }

    func testAssemblesInOrder() throws {
        let id = UUID()
        let assembler = try XCTUnwrap(FileAssembler(fileStart: start(size: 6, chunks: 2, id: id), peerID: "p",
                                                    maxBytes: 100, store: store))
        XCTAssertEqual(assembler.append(SecurePayload(kind: .fileChunk, id: id, chunkIndex: 0, chunk: Data("abc".utf8))),
                       .progress(0.5))
        guard case .complete(let url) = assembler.append(SecurePayload(kind: .fileChunk, id: id, chunkIndex: 1,
                                                                       chunk: Data("def".utf8))) else {
            return XCTFail("not complete")
        }
        XCTAssertEqual(try String(contentsOf: url), "abcdef")
        XCTAssertTrue(url.lastPathComponent.hasSuffix("a_b.txt"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.partURL(id: id).path))
    }

    func testRejectsBadHeaders() {
        XCTAssertNil(FileAssembler(fileStart: start(size: 101, chunks: 1), peerID: "p", maxBytes: 100, store: store))
        XCTAssertNil(FileAssembler(fileStart: start(size: 0, chunks: 1), peerID: "p", maxBytes: 100, store: store))
        XCTAssertNil(FileAssembler(fileStart: start(size: 10, chunks: 99), peerID: "p", maxBytes: 100, store: store))
        XCTAssertNil(FileAssembler(fileStart: SecurePayload(kind: .message), peerID: "p", maxBytes: 100, store: store))
    }

    func testRejectsOutOfOrderAndOversize() throws {
        let a = try XCTUnwrap(FileAssembler(fileStart: start(size: 4, chunks: 2), peerID: "p", maxBytes: 100, store: store))
        XCTAssertEqual(a.append(SecurePayload(kind: .fileChunk, id: a.id, chunkIndex: 1, chunk: Data([1]))), .failed)
        let b = try XCTUnwrap(FileAssembler(fileStart: start(size: 2, chunks: 1), peerID: "p", maxBytes: 100, store: store))
        XCTAssertEqual(b.append(SecurePayload(kind: .fileChunk, id: b.id, chunkIndex: 0, chunk: Data([1, 2, 3]))), .failed)
        let c = try XCTUnwrap(FileAssembler(fileStart: start(size: 4, chunks: 1), peerID: "p", maxBytes: 100, store: store))
        XCTAssertEqual(c.append(SecurePayload(kind: .fileChunk, id: c.id, chunkIndex: 0, chunk: Data([1]))), .failed,
                       "short total")
    }

    func testStallDetection() throws {
        let now = Date()
        let a = try XCTUnwrap(FileAssembler(fileStart: start(size: 4, chunks: 1), peerID: "p", maxBytes: 100,
                                            store: store, now: now))
        XCTAssertFalse(a.isStalled(now: now.addingTimeInterval(10)))
        XCTAssertTrue(a.isStalled(now: now.addingTimeInterval(FileTransferConfig.stallTimeout + 1)))
        a.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.partURL(id: a.id).path))
    }

    func testLeftoverIncomingRemoved() throws {
        _ = try store.beginIncoming(id: UUID())
        store.removeLeftoverIncoming()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.paths.incoming.path))
    }
}
