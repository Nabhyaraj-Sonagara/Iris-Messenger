import XCTest

@MainActor
final class MessageEditTests: XCTestCase {
    private let ana = TestPeer(deviceID: "ana-device", name: "Ana")

    func testEditingChangesTheTextAndTellsThePeer() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        guard let id = await h.befriend(ana) else { return XCTFail("no chat") }
        guard let message = h.service.send(text: "see you at 9", whisper: false, in: id) else { return XCTFail("not sent") }
        await h.settle()
        XCTAssertTrue(h.service.edit(message.id, to: "see you at 10"))
        await h.settle()
        XCTAssertEqual(h.message(message.id)?.text, "see you at 10")
        XCTAssertTrue(h.service.edits.isEdited(message.id))
        let edit = h.transport.sent.last { $0.payload.kind == .edit }?.payload
        XCTAssertEqual(edit?.editOf, message.id)
        XCTAssertEqual(edit?.text, "see you at 10")
        XCTAssertNil(edit?.conversationID, "direct chats carry no conversation ID")
    }

    func testOnlyYourOwnTextCanBeEdited() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        guard let id = await h.befriend(ana) else { return XCTFail("no chat") }
        let theirs = UUID()
        await h.deliver(Harness.text("hello", id: theirs), from: ana)
        XCTAssertFalse(h.service.edit(theirs, to: "changed"))
        XCTAssertEqual(h.message(theirs)?.text, "hello")
        guard let mine = h.service.send(text: "hi", whisper: false, in: id) else { return XCTFail("not sent") }
        XCTAssertFalse(h.service.edit(mine.id, to: "   "), "empty edits are refused")
        XCTAssertFalse(h.service.edit(mine.id, to: "hi"), "no change, no edit")
        // Let the send's outbox flush finish before the store goes away.
        await h.settle()
    }

    func testReceivedEditReplacesTheTextAndIsAcked() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        await h.befriend(ana)
        let id = UUID()
        await h.deliver(Harness.text("lunch?", id: id), from: ana)
        let edit = SecurePayload(kind: .edit, text: "dinner?", sentAt: 100, editOf: id)
        await h.deliver(edit, from: ana)
        XCTAssertEqual(h.message(id)?.text, "dinner?")
        XCTAssertTrue(h.service.edits.isEdited(id))
        XCTAssertTrue(h.transport.sent.contains { $0.payload.kind == .ack && $0.payload.id == edit.id })
    }

    func testAnOlderEditNeverOverwritesANewerOne() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        await h.befriend(ana)
        let id = UUID()
        await h.deliver(Harness.text("v1", id: id), from: ana)
        await h.deliver(SecurePayload(kind: .edit, text: "v3", sentAt: 300, editOf: id), from: ana)
        await h.deliver(SecurePayload(kind: .edit, text: "v2", sentAt: 200, editOf: id), from: ana)
        XCTAssertEqual(h.message(id)?.text, "v3")
    }

    func testNobodyCanEditSomeoneElsesMessage() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        let ben = TestPeer(deviceID: "ben-device", name: "Ben")
        await h.befriend(ana)
        await h.befriend(ben)
        let id = UUID()
        await h.deliver(Harness.text("from Ana", id: id), from: ana)
        await h.deliver(SecurePayload(kind: .edit, text: "Ben was here", sentAt: 100, editOf: id), from: ben)
        XCTAssertEqual(h.message(id)?.text, "from Ana")
        XCTAssertFalse(h.service.edits.isEdited(id))
    }

    func testAnEditBeforeItsMessageIsNotAckedSoItComesAgain() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        await h.befriend(ana)
        let edit = SecurePayload(kind: .edit, text: "later", sentAt: 100, editOf: UUID())
        await h.deliver(edit, from: ana)
        XCTAssertFalse(h.transport.sent.contains { $0.payload.kind == .ack && $0.payload.id == edit.id })
    }

    func testEditsAreKeptAcrossLaunches() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("edits-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let id = UUID()
        MessageEdits(file: file).record(id, at: Date())
        XCTAssertTrue(MessageEdits(file: file).isEdited(id))
    }
}

@MainActor
final class PlaceEditTests: XCTestCase {
    private let maya = TestPeer(deviceID: "maya-device", name: "Maya")
    private let theo = TestPeer(deviceID: "theo-device", name: "Theo")

    private func room(_ h: Harness) async -> UUID? {
        await h.places.openRoom(named: "Hack Night")
        await h.open(maya)
        guard let roomID = h.places.roster?.roomID else { return nil }
        await h.deliver(SecurePayload(kind: .placeKnock, place: PlacePayload(roomID: roomID, name: "Maya")), from: maya)
        if let knock = h.places.knocks.first { await h.places.admit(knock) }
        return roomID
    }

    func testEditingYourPostUpdatesItForEveryone() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        guard await room(h) != nil else { return XCTFail("no room") }
        await h.places.post("pizza at 8")
        guard let post = h.places.posts.last else { return XCTFail("no post") }
        await h.places.edit(post.id, to: "pizza at 9")
        XCTAssertEqual(h.places.posts.last?.text, "pizza at 9")
        XCTAssertNotNil(h.places.posts.last?.editedAt)
        let sent = h.transport.sent.last { $0.payload.kind == .placeEdit }?.payload.place?.post
        XCTAssertEqual(sent?.id, post.id)
        XCTAssertEqual(sent?.text, "pizza at 9")
    }

    func testOnlyTheSenderCanEditAPost() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        guard let roomID = await room(h) else { return XCTFail("no room") }
        let id = UUID()
        let post = PlacePost(id: id, senderID: maya.deviceID, senderName: "Maya", text: "hi all", lamport: 1,
                             sentAt: h.clock.now)
        await h.deliver(SecurePayload(kind: .placePost, place: PlacePayload(roomID: roomID, post: post)), from: maya)
        let forged = PlacePost(id: id, senderID: theo.deviceID, senderName: "Theo", text: "forged", lamport: 1,
                               sentAt: h.clock.now)
        await h.open(theo)
        await h.deliver(SecurePayload(kind: .placeEdit, place: PlacePayload(roomID: roomID, post: forged)), from: theo)
        XCTAssertEqual(h.places.posts.first { $0.id == id }?.text, "hi all")
        h.clock.advance(2)
        await h.deliver(SecurePayload(kind: .placeEdit,
                                      place: PlacePayload(roomID: roomID, post: post.edited(to: "hi everyone",
                                                                                            at: h.clock.now))),
                        from: maya)
        XCTAssertEqual(h.places.posts.first { $0.id == id }?.text, "hi everyone")
        XCTAssertNotNil(h.places.posts.first { $0.id == id }?.editedAt)
    }
}
