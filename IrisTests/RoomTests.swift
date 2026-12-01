import XCTest
import SwiftData

@MainActor
final class RoomTests: XCTestCase {
    var mesh: Mesh!
    var ana: Harness!
    var ben: Harness!
    var cy: Harness!

    override func setUp() async throws {
        mesh = Mesh()
        ana = try mesh.add("ana-device", "Ana")
        ben = try mesh.add("ben-device", "Ben")
        cy = try mesh.add("cy-device", "Cy")
        await mesh.befriendAll()
    }

    override func tearDown() async throws { mesh.cleanUp() }

    private func startRoom(duration: Int? = nil, members: [Harness]? = nil) async throws -> UUID {
        let chosen = (members ?? [ben!, cy!]).map { $0.identity.deviceID }
        let created = await ana.service.createRoom(title: "Huddle", members: chosen, durationSeconds: duration)
        await mesh.pump()
        return try XCTUnwrap(created?.id)
    }

    private func assertNothingOnDisk(_ id: UUID, file: StaticString = #filePath, line: UInt = #line) {
        for node in [ana!, ben!, cy!] {
            XCTAssertNil(node.service.conversation(id), file: file, line: line)
            XCTAssertTrue(node.messages(in: id).isEmpty, file: file, line: line)
            XCTAssertTrue(node.rows().filter { $0.conversationID == id }.isEmpty, file: file, line: line)
        }
    }

    func testCreateDeliversRosterAndMessagesAreLiveOnly() async throws {
        let id = try await startRoom()
        for node in [ben!, cy!] {
            let room = try XCTUnwrap(node.rooms.rooms[id])
            XCTAssertEqual(room.creatorID, ana.identity.deviceID)
            XCTAssertEqual(room.title, "Huddle")
            XCTAssertNil(room.endsAt)
        }
        let rowsBefore = ben.rows().count
        let sent = await ben.service.sendRoomMessage("hi room", in: id)
        XCTAssertEqual(sent?.notDelivered, false)
        await mesh.pump()
        XCTAssertEqual(ana.rooms.rooms[id]?.messages.map(\.text), ["hi room"])
        XCTAssertEqual(cy.rooms.rooms[id]?.messages.map(\.text), ["hi room"])
        XCTAssertEqual(ben.rows().count, rowsBefore, "room payloads never use the outbox")
        XCTAssertFalse(ana.transport.sent.contains { $0.payload.kind == .ack }, "room messages are not acked")
        XCTAssertTrue(ana.ui.incoming.isEmpty, "no sound or badge")
        assertNothingOnDisk(id)
    }

    func testEndsByRoomEnd() async throws {
        let id = try await startRoom()
        await ana.service.endRoom(id)
        await mesh.pump()
        for node in [ana!, ben!, cy!] { XCTAssertNil(node.rooms.rooms[id]) }
        assertNothingOnDisk(id)
    }

    func testEndsWhenDurationPasses() async throws {
        let id = try await startRoom(duration: 300)
        XCTAssertNotNil(ben.rooms.rooms[id]?.endsAt)
        ben.clock.advance(299)
        ben.router.roomTick()
        XCTAssertNotNil(ben.rooms.rooms[id])
        ben.clock.advance(2)
        ben.router.roomTick()
        XCTAssertNil(ben.rooms.rooms[id])
    }

    func testEndsThirtySecondsAfterCreatorDisconnects() async throws {
        let id = try await startRoom()
        await mesh.disconnect(ana, ben)
        ben.router.roomTick()
        ben.clock.advance(20)
        ben.router.roomTick()
        XCTAssertNotNil(ben.rooms.rooms[id], "brief drops are ridden out")
        ben.clock.advance(11)
        ben.router.roomTick()
        XCTAssertNil(ben.rooms.rooms[id])
        XCTAssertNotNil(cy.rooms.rooms[id], "Cy still sees Ana")
    }

    func testReconnectWithinGraceKeepsRoom() async throws {
        let id = try await startRoom()
        await mesh.disconnect(ana, ben)
        ben.router.roomTick()
        ben.clock.advance(20)
        await mesh.connect(ana, ben)
        ben.router.roomTick()
        ben.clock.advance(20)
        ben.router.roomTick()
        XCTAssertNotNil(ben.rooms.rooms[id])
    }

    func testCreatorQuitEndsRoomsForEveryone() async throws {
        let id = try await startRoom()
        await ana.service.endAllRooms()
        await mesh.pump()
        XCTAssertTrue(ana.rooms.rooms.isEmpty)
        XCTAssertNil(ben.rooms.rooms[id])
        XCTAssertNil(cy.rooms.rooms[id])
    }

    func testNonCreatorLeavingOnlyLeavesLocally() async throws {
        let id = try await startRoom()
        await ben.service.endRoom(id)
        await mesh.pump()
        XCTAssertNil(ben.rooms.rooms[id])
        XCTAssertNotNil(ana.rooms.rooms[id])
        XCTAssertNotNil(cy.rooms.rooms[id])
    }

    func testRoomEndFromNonCreatorIgnored() async throws {
        let id = try await startRoom()
        await cy.deliver(SecurePayload(kind: .roomEnd, conversationID: id), from: mesh.peer(ben))
        XCTAssertNotNil(cy.rooms.rooms[id])
    }

    func testRostersFromRequestsAndWithoutLocalDeviceRefused() async throws {
        let stranger = TestPeer(deviceID: "stranger", name: "S")
        await ben.open(stranger)
        let roster = RosterPayload(epoch: 1, title: "x", adminID: "stranger", isRoom: true, durationSeconds: nil,
                                   members: [RosterMember(deviceID: "stranger", publicKey: stranger.publicKey, name: "S"),
                                             RosterMember(deviceID: ben.identity.deviceID,
                                                          publicKey: ben.identity.publicKey, name: "Ben")])
        let id = UUID()
        await ben.deliver(SecurePayload(kind: .roster, conversationID: id, roster: roster), from: stranger)
        XCTAssertNil(ben.rooms.rooms[id], "unknown sender")

        let omitsBen = RosterPayload(epoch: 1, title: "x", adminID: ana.identity.deviceID, isRoom: true,
                                     durationSeconds: nil,
                                     members: [RosterMember(deviceID: ana.identity.deviceID,
                                                            publicKey: ana.identity.publicKey, name: "Ana")])
        await ben.deliver(SecurePayload(kind: .roster, conversationID: id, roster: omitsBen), from: mesh.peer(ana))
        XCTAssertNil(ben.rooms.rooms[id], "local device missing")

        let wrongAdmin = RosterPayload(epoch: 1, title: "x", adminID: cy.identity.deviceID, isRoom: true,
                                       durationSeconds: nil,
                                       members: [RosterMember(deviceID: ben.identity.deviceID,
                                                              publicKey: ben.identity.publicKey, name: "Ben")])
        await ben.deliver(SecurePayload(kind: .roster, conversationID: id, roster: wrongAdmin), from: mesh.peer(ana))
        XCTAssertNil(ben.rooms.rooms[id], "sender must be the admin")
        XCTAssertNil(ben.contact("stranger"), "rooms never create contacts")
    }

    func testCoMemberWhoIsNotAContactUsesRoomScopedPin() async throws {
        // Dee is Ana's contact only. Ben learns Dee's key from the room roster.
        let dee = try mesh.add("dee-device", "Dee")
        await ana.open(mesh.peer(dee)); await dee.open(mesh.peer(ana))
        _ = await ana.router.openChat(withPeer: mesh.peer(dee).peerID)
        _ = await dee.router.openChat(withPeer: mesh.peer(ana).peerID)
        let id = try await startRoom(members: [ben!, dee])
        XCTAssertNil(ben.contact(dee.identity.deviceID), "rooms never create contacts")
        await mesh.connect(ben, dee)
        _ = await dee.service.sendRoomMessage("from dee", in: id)
        await mesh.pump()
        XCTAssertEqual(ben.rooms.rooms[id]?.messages.map(\.text), ["from dee"])

        // A different key claiming Dee's device ID is not the room pin.
        let impostor = TestPeer(deviceID: dee.identity.deviceID, name: "Dee")
        await ben.open(impostor)
        await ben.deliver(SecurePayload(kind: .message, text: "fake", conversationID: id, lamport: 9), from: impostor)
        XCTAssertFalse(ben.rooms.rooms[id]?.messages.contains { $0.text == "fake" } ?? true)
        assertNothingOnDisk(id)
    }

    func testOfflineMemberMarksNotDeliveredAndMemberWithoutRoomsCapSkipped() async throws {
        var oldCy = mesh.peer(cy)
        oldCy.caps = ["ack", "groups", "verify"]
        await ana.close(mesh.peer(cy))
        await ana.open(oldCy)
        ana.contact(cy.identity.deviceID)?.caps = oldCy.caps
        let created = await ana.service.createRoom(members: [ben.identity.deviceID, cy.identity.deviceID],
                                                   durationSeconds: nil)
        XCTAssertEqual(created?.needsUpdate, ["Cy"])
        let id = try XCTUnwrap(created?.id)
        XCTAssertEqual(ana.rooms.rooms[id]?.members.count, 2)
        await mesh.pump()
        await mesh.disconnect(ana, ben)
        let message = await ana.service.sendRoomMessage("anyone?", in: id)
        XCTAssertEqual(message?.notDelivered, true)
    }

    func testUnknownRoomMessageDropped() async {
        await ben.deliver(SecurePayload(kind: .message, text: "lost", conversationID: UUID(), lamport: 1),
                          from: mesh.peer(ana))
        XCTAssertTrue(ben.rooms.rooms.isEmpty)
    }

    func testRoomStoreBasics() {
        let store = RoomStore()
        let id = UUID()
        store.insert(Room(id: id, creatorID: "me", title: "t", members: [], endsAt: nil))
        XCTAssertNotNil(store.append(text: "a", from: "me", lamport: 2, to: id, now: Date()))
        let dupID = UUID()
        XCTAssertNotNil(store.append(text: "b", from: "x", id: dupID, lamport: 1, to: id, now: Date()))
        XCTAssertNil(store.append(text: "b", from: "x", id: dupID, lamport: 1, to: id, now: Date()), "duplicate")
        XCTAssertEqual(store.rooms[id]?.messages.map(\.text), ["b", "a"], "Lamport order")
        XCTAssertNil(store.append(text: "c", from: "me", to: UUID(), now: Date()))
        store.markNotDelivered(UUID(), in: id)
        XCTAssertEqual(store.tick(now: Date(), localDeviceID: "me") { _ in false }, [], "own room never times out")
        store.removeAll()
        XCTAssertTrue(store.rooms.isEmpty)
    }

    func testRoomCapabilityIsRooms() {
        let id = UUID()
        ana.rooms.insert(Room(id: id, creatorID: ana.identity.deviceID, title: "t", members: [], endsAt: nil))
        XCTAssertTrue(ana.router.isRoom(id))
        XCTAssertFalse(ana.router.isRoom(nil))
        XCTAssertEqual(Capability.required(for: SecurePayload(kind: .message, conversationID: id),
                                           isRoomConversation: ana.router.isRoom(id)), .rooms)
    }
}
