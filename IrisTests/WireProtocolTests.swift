import XCTest

final class WireProtocolTests: XCTestCase {

    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: BundleToken.self).url(forResource: name, withExtension: "json"),
                                "missing fixture \(name).json")
        return try Data(contentsOf: url)
    }

    func testHelloFixtureDecodes() throws {
        let packet = try WireCoding.decoder().decode(WirePacket.self, from: fixture("hello"))
        XCTAssertEqual(packet.type, .hello)
        XCTAssertEqual(packet.proto, 2)
        XCTAssertEqual(packet.caps, ["ack", "groups", "rooms", "verify"])
        let fields = try XCTUnwrap(packet.helloFields)
        XCTAssertEqual(fields.staticKey, Data(repeating: 1, count: 32))
        XCTAssertEqual(fields.peerID, Identity.fingerprint(fields.staticKey))
    }

    func testReadyFixtureDecodes() throws {
        let payload = try WireCoding.decoder().decode(SecurePayload.self, from: fixture("ready"))
        XCTAssertEqual(payload.kind, .ready)
        XCTAssertEqual(payload.transcript, Data(repeating: 7, count: 32))
        XCTAssertEqual(payload.deviceID, "3d8ff696cfe7ac650d7c767735ae3ce1")
        XCTAssertEqual(payload.name, "Ana's MacBook")
    }

    func testMessageFixtureUsesDefaults() throws {
        let payload = try WireCoding.decoder().decode(SecurePayload.self, from: fixture("message"))
        XCTAssertEqual(payload.kind, .message)
        XCTAssertEqual(payload.text, "hi")
        XCTAssertFalse(payload.isWhisper)
        XCTAssertEqual(payload.sentAt, 0)
        XCTAssertEqual(payload.lamport, 3)
        XCTAssertNil(payload.conversationID)
    }

    func testRosterFixtureDecodesIgnoringUnknownFields() throws {
        let payload = try WireCoding.decoder().decode(SecurePayload.self, from: fixture("roster"))
        let roster = try XCTUnwrap(payload.roster)
        XCTAssertEqual(roster.epoch, 2)
        XCTAssertEqual(roster.members.map(\.deviceID), ["aaaa", "bbbb"])
        XCTAssertFalse(roster.isRoom)
        XCTAssertNil(roster.durationSeconds)
    }

    func testEpochSyncFixtureDecodes() throws {
        let payload = try WireCoding.decoder().decode(SecurePayload.self, from: fixture("epochSync"))
        XCTAssertEqual(payload.epochs, [EpochEntry(conversationID: UUID(uuidString: "803A4BF7-E15A-43E1-94F2-C148A3D608F9")!, epoch: 4)])
    }

    func testUnknownTypesDecodeAsUnknown() throws {
        let packet = try WireCoding.decoder().decode(WirePacket.self, from: Data(#"{"type":"teleport","peerID":"x"}"#.utf8))
        XCTAssertEqual(packet.type, .unknown)
        XCTAssertNil(packet.helloFields)
        let payload = try WireCoding.decoder().decode(SecurePayload.self,
                                                      from: Data(#"{"kind":"hologram","id":"0E5D1B5A-2C4E-4F1B-9E1A-1B2C3D4E5F60"}"#.utf8))
        XCTAssertEqual(payload.kind, .unknown)
    }

    func testMissingRequiredFieldsFail() {
        XCTAssertThrowsError(try WireCoding.decoder().decode(SecurePayload.self, from: Data(#"{"kind":"message"}"#.utf8)))
    }

    func testRoundTripKeepsEveryField() throws {
        let original = SecurePayload(kind: .fileStart, text: "t", isWhisper: true, sentAt: 5, echo: 6,
                                     fileName: "f", fileSize: 7, totalChunks: 1, chunkIndex: 0, chunk: Data([1]),
                                     fileDecision: .alreadyHave, isTyping: true, conversationID: UUID(),
                                     lamport: 8, epoch: 9, transcript: Data([2]), deviceID: "d", name: "n",
                                     roster: nil, epochs: [], commit: Data([3]), nonce: Data([4]))
        let decoded = try WireCoding.decoder().decode(SecurePayload.self, from: WireCoding.encoder().encode(original))
        XCTAssertEqual(decoded.fileDecision, .alreadyHave)
        XCTAssertEqual(decoded.conversationID, original.conversationID)
        XCTAssertEqual(decoded.commit, Data([3]))
        XCTAssertEqual(decoded.nonce, Data([4]))
        XCTAssertEqual(decoded.isWhisper, true)
        let copy = SecurePayload(copying: original, kind: .fileChunk, id: UUID())
        XCTAssertEqual(copy.kind, .fileChunk)
        XCTAssertEqual(copy.fileName, "f")
    }

    func testCapabilityTable() {
        let group = UUID()
        func required(_ kind: PayloadKind, group: UUID? = nil, room: Bool = false, rosterRoom: Bool? = nil) -> Capability? {
            var payload = SecurePayload(kind: kind, conversationID: group)
            if let rosterRoom {
                payload.roster = RosterPayload(epoch: 1, title: "", adminID: "", isRoom: rosterRoom,
                                               durationSeconds: nil, members: [])
            }
            return Capability.required(for: payload, isRoomConversation: room)
        }
        XCTAssertNil(required(.message))
        XCTAssertNil(required(.nudge))
        XCTAssertNil(required(.fileStart))
        XCTAssertEqual(required(.message, group: group), .groups)
        XCTAssertEqual(required(.typing, group: group), .groups)
        XCTAssertEqual(required(.fileChunk, group: group, room: true), .rooms)
        XCTAssertEqual(required(.roster, rosterRoom: false), .groups)
        XCTAssertEqual(required(.roster, rosterRoom: true), .rooms)
        XCTAssertEqual(required(.roomEnd), .rooms)
        XCTAssertEqual(required(.epochSync), .groups)
        XCTAssertEqual(required(.leave), .groups)
        XCTAssertEqual(required(.ack), .ack)
        XCTAssertEqual(required(.verifyCommit), .verify)
        XCTAssertEqual(required(.verifyNonce), .verify)
        XCTAssertEqual(required(.verifyReveal), .verify)
        XCTAssertNil(required(.ping))
        XCTAssertNil(required(.fileReply))
        XCTAssertNil(required(.ready))
        XCTAssertEqual(required(.placePost), .place)
        XCTAssertEqual(required(.placeKnock), .place)
        XCTAssertEqual(Capability.advertisedRaw, ["ack", "groups", "rooms", "verify", "place", "live", "edit"])
        XCTAssertTrue(PayloadKind.placeRoster.isPlace)
        XCTAssertFalse(PayloadKind.roster.isPlace)
        XCTAssertTrue(PayloadKind.verifyNonce.isVerify)
        XCTAssertFalse(PayloadKind.message.isVerify)
    }

    func testFrameCodec() throws {
        let packet = WirePacket(type: .sealed, peerID: "p", ciphertext: Data([1, 2, 3]))
        let body = try FrameCodec.encodeBody(packet)
        let frame = FrameCodec.frame(body: body)
        XCTAssertEqual(FrameCodec.length(from: frame.prefix(4)), body.count)
        XCTAssertEqual(frame.dropFirst(4), body)
        XCTAssertEqual(FrameCodec.length(from: Data([1])), -1)
    }

    func testEncodeBodyThrowsOversized() {
        let huge = WirePacket(type: .sealed, peerID: "p", ciphertext: Data(count: FrameCodec.maxFrameLength))
        XCTAssertThrowsError(try FrameCodec.encodeBody(huge)) {
            XCTAssertTrue($0 is FrameCodec.FrameError)
        }
    }
}
