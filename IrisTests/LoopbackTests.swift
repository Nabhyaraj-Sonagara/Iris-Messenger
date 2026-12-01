import XCTest
import CryptoKit

/// Collects a transport's events from any thread.
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [NetworkEvent] = []

    func append(_ event: NetworkEvent) {
        lock.lock(); items.append(event); lock.unlock()
    }

    var events: [NetworkEvent] {
        lock.lock(); defer { lock.unlock() }
        return items
    }

    var opened: [(peerID: String, deviceID: String, caps: [String])] {
        events.compactMap {
            if case let .sessionOpened(peerID, deviceID, _, _, caps, _, _) = $0 { return (peerID, deviceID, caps) }
            return nil
        }
    }

    var payloads: [SecurePayload] {
        events.compactMap {
            if case let .payload(_, payload) = $0 { return payload }
            return nil
        }
    }

    var completedFiles: [URL] {
        events.compactMap {
            if case let .fileComplete(_, _, url) = $0 { return url }
            return nil
        }
    }

    var transcripts: [Data] {
        events.compactMap {
            if case let .sessionOpened(_, _, _, _, _, _, transcript) = $0 { return transcript }
            return nil
        }
    }
}

final class AcceptAll: FileApprover, @unchecked Sendable {
    func decide(fileStart: SecurePayload, from peerID: String) async -> FileDecision {
        .accept(maxBytes: FileTransferConfig.maxFileBytes)
    }
}

final class LoopbackTests: XCTestCase {
    var bases: [URL] = []
    var managers: [SessionManager] = []

    override func tearDown() async throws {
        for manager in managers { await manager.stop() }
        for base in bases { try? FileManager.default.removeItem(at: base) }
    }

    private func make(_ name: String, key: Curve25519.KeyAgreement.PrivateKey = .init(),
                      deviceID: String? = nil) async throws -> (SessionManager, Identity, EventLog) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("Loop-\(UUID())", isDirectory: true)
        bases.append(base)
        let identity = Identity(privateKey: key, deviceID: deviceID ?? "\(name)-device", displayName: name)
        let manager = SessionManager(identity: identity, attachments: AttachmentStore(paths: AppPaths(base: base)),
                                     port: 0, advertise: false, browse: false)
        managers.append(manager)
        let log = EventLog()
        let stream = manager.events
        Task.detached {
            for await event in stream { log.append(event) }
        }
        try await manager.start()
        return (manager, identity, log)
    }

    private func waitFor(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    func testHandshakeMessageAckAndClose() async throws {
        let (a, ida, logA) = try await make("A")
        let (b, idb, logB) = try await make("B")
        let port = await b.boundPort
        XCTAssertGreaterThan(port, 0)
        await a.connect(toHost: "127.0.0.1", port: port)
        await waitFor { !logA.opened.isEmpty && !logB.opened.isEmpty }
        XCTAssertEqual(logA.opened.first?.peerID, idb.peerID)
        XCTAssertEqual(logA.opened.first?.deviceID, idb.deviceID)
        XCTAssertEqual(logB.opened.first?.peerID, ida.peerID)
        XCTAssertEqual(logB.opened.first?.caps, Capability.advertisedRaw)
        XCTAssertEqual(logA.transcripts.first, logB.transcripts.first, "both sides agree on the transcript")
        if case let .sessionOpened(_, _, _, _, _, address, _)? = logA.events.first(where: {
            if case .sessionOpened = $0 { return true } else { return false }
        }) {
            XCTAssertEqual(address, "127.0.0.1")
        }
        let capsOfB = await a.caps(of: idb.peerID)
        XCTAssertEqual(capsOfB, Capability.advertisedRaw)

        let sent = await a.send(SecurePayload(kind: .message, text: "hello"), toPeer: idb.peerID)
        XCTAssertTrue(sent)
        await waitFor { logB.payloads.contains { $0.text == "hello" } }
        XCTAssertTrue(logB.payloads.contains { $0.text == "hello" })

        let ackID = UUID()
        _ = await b.send(SecurePayload(kind: .ack, id: ackID), toPeer: ida.peerID)
        await waitFor { logA.payloads.contains { $0.kind == .ack && $0.id == ackID } }
        XCTAssertTrue(logA.payloads.contains { $0.kind == .ack && $0.id == ackID })

        let unknown = await a.send(SecurePayload(kind: .message), toPeer: "nobody")
        XCTAssertFalse(unknown)

        await a.close(peerID: idb.peerID)
        await waitFor {
            logB.events.contains { if case .sessionClosed = $0 { return true } else { return false } }
        }
        XCTAssertTrue(logB.events.contains { if case .sessionClosed = $0 { return true } else { return false } })
    }

    func testOneMegabyteFileTransfersWithPacing() async throws {
        let (a, _, logA) = try await make("A")
        let (b, idb, logB) = try await make("B")
        let approver = AcceptAll()   // the transport holds it weakly
        await b.setFileApprover(approver)
        await a.connect(toHost: "127.0.0.1", port: await b.boundPort)
        await waitFor { !logA.opened.isEmpty && !logB.opened.isEmpty }

        let source = bases[0].appendingPathComponent("big.bin")
        try FileManager.default.createDirectory(at: bases[0], withIntermediateDirectories: true)
        let bytes = Data((0..<(1024 * 1024)).map { UInt8($0 % 253) })
        try bytes.write(to: source)
        let id = UUID()
        let result = await a.sendFile(at: source, id: id, name: "big.bin", toPeer: idb.peerID,
                                      payloadTemplate: SecurePayload(kind: .fileStart))
        XCTAssertEqual(result, .delivered)
        await waitFor { !logB.completedFiles.isEmpty }
        let received = try XCTUnwrap(logB.completedFiles.first)
        XCTAssertEqual(try Data(contentsOf: received), bytes)
        XCTAssertTrue(logA.events.contains {
            if case .fileProgress(let progressID, _) = $0 { return progressID == id } else { return false }
        })
        withExtendedLifetime(approver) {}
    }

    func testRefusedFileIsNeverStreamed() async throws {
        let (a, _, logA) = try await make("A")
        let (b, idb, logB) = try await make("B")   // no approver: refuse
        await a.connect(toHost: "127.0.0.1", port: await b.boundPort)
        await waitFor { !logA.opened.isEmpty && !logB.opened.isEmpty }
        let source = bases[0].appendingPathComponent("x.bin")
        try FileManager.default.createDirectory(at: bases[0], withIntermediateDirectories: true)
        try Data(repeating: 1, count: 1000).write(to: source)
        let result = await a.sendFile(at: source, id: UUID(), name: "x.bin", toPeer: idb.peerID,
                                      payloadTemplate: SecurePayload(kind: .fileStart))
        XCTAssertEqual(result, .refused)
        XCTAssertTrue(logB.completedFiles.isEmpty)
    }

    func testRefusesOwnPeerID() async throws {
        let key = Curve25519.KeyAgreement.PrivateKey()
        let (a, _, logA) = try await make("A", key: key, deviceID: "a-device")
        let (b, _, logB) = try await make("B", key: key, deviceID: "b-device")
        await a.connect(toHost: "127.0.0.1", port: await b.boundPort)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertTrue(logA.opened.isEmpty)
        XCTAssertTrue(logB.opened.isEmpty)
    }

    func testRefusesOwnDeviceIDInReady() async throws {
        let (a, _, logA) = try await make("A", deviceID: "same-device")
        let (b, _, logB) = try await make("B", deviceID: "same-device")
        await a.connect(toHost: "127.0.0.1", port: await b.boundPort)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertTrue(logA.opened.isEmpty)
        XCTAssertTrue(logB.opened.isEmpty)
    }

    func testSimultaneousDialKeepsOneSession() async throws {
        let (a, ida, logA) = try await make("A")
        let (b, idb, logB) = try await make("B")
        async let one: Void = a.connect(toHost: "127.0.0.1", port: await b.boundPort)
        async let two: Void = b.connect(toHost: "127.0.0.1", port: await a.boundPort)
        _ = await (one, two)
        await waitFor { !logA.opened.isEmpty && !logB.opened.isEmpty }
        try await Task.sleep(for: .milliseconds(500))
        // Whatever the race, each side ends with a working session to the other.
        let fromA = await a.send(SecurePayload(kind: .message, text: "a"), toPeer: idb.peerID)
        let fromB = await b.send(SecurePayload(kind: .message, text: "b"), toPeer: ida.peerID)
        XCTAssertTrue(fromA)
        XCTAssertTrue(fromB)
        await waitFor { logB.payloads.contains { $0.text == "a" } && logA.payloads.contains { $0.text == "b" } }
        XCTAssertTrue(logB.payloads.contains { $0.text == "a" })
        XCTAssertTrue(logA.payloads.contains { $0.text == "b" })
    }
}
