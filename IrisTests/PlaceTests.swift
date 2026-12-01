import XCTest

/// The place Room's rules (pure).
final class PlaceRulesTests: XCTestCase {

    private func member(_ id: String) -> PlaceMember {
        PlaceMember(deviceID: id, name: id.capitalized, publicKey: Data(id.utf8))
    }

    func testNewRoomHasTheHostOnly() {
        let room = PlaceRules.newRoom(name: "  ", host: member("theo"))
        XCTAssertEqual(room.name, "Theo's Room")
        XCTAssertEqual(room.hostID, "theo")
        XCTAssertEqual(room.members.map(\.deviceID), ["theo"])
        XCTAssertEqual(room.version, 1)
        XCTAssertFalse(room.letEveryoneIn)
    }

    func testAdmission() {
        var room = PlaceRules.newRoom(name: "Hack Night", host: member("theo"))
        XCTAssertEqual(PlaceRules.admission(of: "maya", to: room), .admit)
        room = PlaceRules.admitting(member("maya"), to: room)
        XCTAssertEqual(room.version, 2)
        XCTAssertEqual(PlaceRules.admission(of: "maya", to: room), .alreadyIn)
        XCTAssertEqual(PlaceRules.admitting(member("maya"), to: room), room, "admitting twice changes nothing")
        room = PlaceRules.removing("maya", from: room)
        XCTAssertEqual(PlaceRules.admission(of: "maya", to: room), .removed)
        for n in 0..<(PlaceRoster.maxMembers - 1) { room = PlaceRules.admitting(member("m\(n)"), to: room) }
        XCTAssertEqual(room.members.count, PlaceRoster.maxMembers)
        XCTAssertEqual(PlaceRules.admission(of: "late", to: room), .full)
    }

    func testRemovingAndLeaving() {
        var room = PlaceRules.newRoom(name: "R", host: member("theo"))
        room = PlaceRules.admitting(member("maya"), to: room)
        room = PlaceRules.admitting(member("sam"), to: room)
        XCTAssertEqual(PlaceRules.removing("theo", from: room), room, "the host can't be removed")
        let removed = PlaceRules.removing("maya", from: room)
        XCTAssertFalse(removed.contains("maya"))
        XCTAssertEqual(removed.removed, ["maya"])
        XCTAssertEqual(removed.version, room.version + 1)
        let left = PlaceRules.leaving("sam", from: room)
        XCTAssertFalse(left.contains("sam"))
        XCTAssertTrue(left.removed.isEmpty, "leaving isn't removal: they may knock again")
        XCTAssertEqual(PlaceRules.admission(of: "sam", to: left), .admit)
    }

    func testSuccessorIsLongestPresentReachableMember() {
        var room = PlaceRules.newRoom(name: "R", host: member("theo"))
        for id in ["maya", "sam", "ana"] { room = PlaceRules.admitting(member(id), to: room) }
        XCTAssertEqual(PlaceRules.successor(of: room), "maya")
        XCTAssertEqual(PlaceRules.successor(of: room, unreachable: ["maya"]), "sam")
        XCTAssertNil(PlaceRules.successor(of: PlaceRules.newRoom(name: "R", host: member("x"))))
        let handed = PlaceRules.handingOff(room, to: "maya", removingHost: true)
        XCTAssertEqual(handed.hostID, "maya")
        XCTAssertFalse(handed.contains("theo"))
        XCTAssertEqual(handed.version, room.version + 1)
        XCTAssertEqual(PlaceRules.handingOff(room, to: "stranger", removingHost: true), room)
    }

    func testRosterAcceptance() {
        var room = PlaceRules.newRoom(name: "R", host: member("theo"))
        room = PlaceRules.admitting(member("maya"), to: room)
        let newer = PlaceRules.admitting(member("sam"), to: room)
        XCTAssertTrue(PlaceRules.shouldAccept(newer, over: room, from: "theo"))
        XCTAssertFalse(PlaceRules.shouldAccept(room, over: newer, from: "theo"), "never backwards")
        XCTAssertFalse(PlaceRules.shouldAccept(newer, over: room, from: "maya"), "only the host changes the roster")
        let takeover = PlaceRules.handingOff(room, to: "maya", removingHost: true)
        XCTAssertTrue(PlaceRules.shouldAccept(takeover, over: room, from: "maya"))
        XCTAssertFalse(PlaceRules.shouldAccept(takeover, over: room, from: "sam"))
        var other = newer
        other = PlaceRoster(roomID: UUID(), name: "X", hostID: "theo", version: 99, members: newer.members)
        XCTAssertFalse(PlaceRules.shouldAccept(other, over: room, from: "theo"), "another room")
    }

    func testHistoryLimits() {
        let posts = (0..<300).map {
            PlacePost(id: UUID(), senderID: "s", senderName: "S", text: "post \($0)", lamport: $0, sentAt: Date())
        }
        let history = PlaceRules.history(posts)
        XCTAssertEqual(history.count, PlaceRules.historyLimit)
        XCTAssertEqual(history.last?.text, "post 299")
        let big = (0..<200).map {
            PlacePost(id: UUID(), senderID: "s", senderName: "S", text: String(repeating: "x", count: 2000),
                      lamport: $0, sentAt: Date())
        }
        XCTAssertLessThanOrEqual(PlaceRules.history(big).count * 2001, PlaceRules.historyBytes)
        XCTAssertEqual(PlaceRules.history(big).last?.lamport, 199)
    }

    func testMergingDedupesAndOrders() {
        let a = PlacePost(id: UUID(), senderID: "a", senderName: "A", text: "1", lamport: 2, sentAt: Date())
        let b = PlacePost(id: UUID(), senderID: "b", senderName: "B", text: "2", lamport: 1, sentAt: Date())
        let merged = PlaceRules.merging([a, b, a], into: [a])
        XCTAssertEqual(merged.map(\.lamport), [1, 2])
    }

    func testValidText() {
        XCTAssertEqual(PlaceRules.validText("  hi \n"), "hi")
        XCTAssertNil(PlaceRules.validText("   "))
        XCTAssertNil(PlaceRules.validText(String(repeating: "x", count: PlaceRules.maxPostLength + 1)))
    }

    func testRateLimiter() {
        var limiter = PlaceRateLimiter()
        let start = Date(timeIntervalSince1970: 0)
        XCTAssertTrue(limiter.allow("m", at: start))
        XCTAssertTrue(limiter.allow("m", at: start))
        XCTAssertFalse(limiter.allow("m", at: start), "3 in one second")
        XCTAssertTrue(limiter.allow("other", at: start), "per member")
        var allowed = 2
        for i in 1..<120 where limiter.allow("m", at: start.addingTimeInterval(Double(i) * 0.5)) { allowed += 1 }
        XCTAssertEqual(allowed, PlaceRateLimiter.perMinute, "30 a minute")
    }

    func testAdvertTXT() {
        let advert = PlaceAdvert(roomID: UUID(), name: "Hack Night", count: 3)
        XCTAssertEqual(PlaceAdvert(txt: advert.txt), advert)
        XCTAssertNil(PlaceAdvert(txt: ["id": "x"]))
        XCTAssertEqual(PlaceAdvert.clip("ééééé", bytes: 5), "éé")
    }

    func testArchiveRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("places-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = PlaceArchive(directory: dir)
        let post = PlacePost(id: UUID(), senderID: "s", senderName: "S", text: "hi", lamport: 1,
                             sentAt: Date(timeIntervalSince1970: 100))
        let record = PlaceRecord(roomID: UUID(), name: "R", hostName: "Theo", joinedAt: Date(timeIntervalSince1970: 50),
                                 leftAt: nil, people: ["Theo"], posts: [post])
        archive.save(record)
        XCTAssertEqual(archive.load(record.roomID), record)
        XCTAssertEqual(archive.loadAll().count, 1)
        archive.delete(record.roomID)
        XCTAssertTrue(archive.loadAll().isEmpty)
    }
}

/// The place Room over the router, with a fake transport.
@MainActor
final class PlaceEngineTests: XCTestCase {
    private var h: Harness!
    private let maya = TestPeer(deviceID: "maya-device", name: "Maya")
    private let sam = TestPeer(deviceID: "sam-device", name: "Sam")

    override func setUp() async throws {
        h = try Harness()
    }

    override func tearDown() async throws {
        h.cleanUp()
    }

    private func knock(from peer: TestPeer) async {
        guard let room = h.places.roster else { return XCTFail("no room") }
        await h.deliver(SecurePayload(kind: .placeKnock, place: PlacePayload(roomID: room.roomID, name: peer.identity.displayName)),
                        from: peer)
    }

    private func post(_ text: String, from peer: TestPeer, id: UUID = UUID()) async {
        guard let room = h.places.roster else { return XCTFail("no room") }
        let post = PlacePost(id: id, senderID: peer.deviceID, senderName: "Anyone", text: text, lamport: 1,
                             sentAt: h.clock.now)
        await h.deliver(SecurePayload(kind: .placePost, place: PlacePayload(roomID: room.roomID, post: post)), from: peer)
    }

    private func hostWithMaya() async {
        await h.places.openRoom(named: "Hack Night")
        await h.open(maya)
        await knock(from: maya)
        if let knock = h.places.knocks.first { await h.places.admit(knock) }
    }

    func testOpeningARoomAdvertisesIt() async {
        await h.places.openRoom(named: "Hack Night")
        XCTAssertTrue(h.places.isHost)
        XCTAssertEqual(h.transport.advertisedPlaces.last??.name, "Hack Night")
        XCTAssertEqual(h.transport.advertisedPlaces.last??.count, 1)
    }

    func testKnockWaitsForTheHostThenAdmits() async {
        await h.places.openRoom(named: "Hack Night")
        await h.open(maya)
        await knock(from: maya)
        XCTAssertEqual(h.places.knocks.map(\.deviceID), [maya.deviceID])
        XCTAssertFalse(h.places.roster!.contains(maya.deviceID), "nobody gets in without the host")
        await h.places.admit(h.places.knocks[0])
        XCTAssertTrue(h.places.roster!.contains(maya.deviceID))
        XCTAssertEqual(h.transport.sentKinds(to: maya.peerID), [.placeAdmit])
        XCTAssertEqual(h.transport.advertisedPlaces.last??.count, 2)
        XCTAssertNil(h.contact(maya.deviceID), "being in a Room never makes a contact")
    }

    func testLetEveryoneInAdmitsAtOnce() async {
        await h.places.openRoom(named: "Party")
        await h.places.setLetEveryoneIn(true)
        await h.open(maya)
        await knock(from: maya)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(h.places.roster!.contains(maya.deviceID))
        XCTAssertTrue(h.places.knocks.isEmpty)
    }

    func testPostsFromMembersOnly() async {
        await hostWithMaya()
        await h.open(sam)
        await post("hi all", from: maya)
        await post("let me in", from: sam)
        XCTAssertEqual(h.places.posts.map(\.text), ["hi all"])
        XCTAssertEqual(h.places.posts.first?.senderName, "Maya", "names come from the roster")
    }

    func testPostsAreRateLimited() async {
        await hostWithMaya()
        for n in 0..<5 { await post("spam \(n)", from: maya) }
        XCTAssertEqual(h.places.posts.count, PlaceRateLimiter.perSecond)
    }

    func testRemovedMemberCannotPostOrKnockAgain() async {
        await hostWithMaya()
        await h.places.remove(maya.deviceID)
        XCTAssertFalse(h.places.roster!.contains(maya.deviceID))
        XCTAssertEqual(h.transport.sentKinds(to: maya.peerID).last, .placeRoster, "told they were removed")
        h.clock.advance(5)
        await post("still here?", from: maya)
        XCTAssertTrue(h.places.posts.isEmpty)
        await knock(from: maya)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(h.places.knocks.isEmpty)
        XCTAssertEqual(h.transport.sentKinds(to: maya.peerID).last, .placeDeny)
    }

    func testMyPostsGoToEveryMember() async {
        await hostWithMaya()
        await h.places.post("pizza's here")
        XCTAssertEqual(h.places.posts.map(\.text), ["pizza's here"])
        XCTAssertEqual(h.transport.sentKinds(to: maya.peerID).last, .placePost)
    }

    func testGuestKnocksAndIsLetIn() async {
        let theo = TestPeer(deviceID: "theo-device", name: "Theo")
        let roomID = UUID()
        let advert = PlaceAdvert(roomID: roomID, name: "Hack Night", count: 1)
        await h.open(theo)
        await h.router.handle(.presence([PeerPresence(peerID: theo.peerID, name: "Theo", state: .connected,
                                                      latency: nil, place: advert)]))
        XCTAssertEqual(h.places.nearby.map(\.advert), [advert])
        await h.places.knock(on: h.places.nearby[0])
        XCTAssertEqual(h.transport.sentKinds(to: theo.peerID), [.placeKnock])
        XCTAssertNotNil(h.places.knocking)

        let host = PlaceMember(deviceID: theo.deviceID, name: "Theo", publicKey: theo.publicKey)
        let me = PlaceMember(deviceID: h.identity.deviceID, name: "Me", publicKey: h.identity.publicKey)
        var roster = PlaceRules.newRoom(id: roomID, name: "Hack Night", host: host)
        roster = PlaceRules.admitting(me, to: roster)
        let earlier = PlacePost(id: UUID(), senderID: theo.deviceID, senderName: "Theo", text: "welcome",
                                lamport: 1, sentAt: h.clock.now)
        await h.deliver(SecurePayload(kind: .placeAdmit,
                                      place: PlacePayload(roomID: roomID, roster: roster, posts: [earlier])),
                        from: theo)
        XCTAssertTrue(h.places.isInside)
        XCTAssertFalse(h.places.isHost)
        XCTAssertNil(h.places.knocking)
        XCTAssertEqual(h.places.posts.map(\.text), ["welcome"])
    }

    func testAdmitFromSomeoneElseIsIgnored() async {
        let theo = TestPeer(deviceID: "theo-device", name: "Theo")
        let roomID = UUID()
        await h.open(theo)
        await h.open(maya)
        await h.router.handle(.presence([PeerPresence(peerID: theo.peerID, name: "Theo", state: .connected,
                                                      latency: nil,
                                                      place: PlaceAdvert(roomID: roomID, name: "R", count: 1))]))
        await h.places.knock(on: h.places.nearby[0])
        let fake = PlaceMember(deviceID: maya.deviceID, name: "Maya", publicKey: maya.publicKey)
        let me = PlaceMember(deviceID: h.identity.deviceID, name: "Me", publicKey: h.identity.publicKey)
        let roster = PlaceRules.admitting(me, to: PlaceRules.newRoom(id: roomID, name: "R", host: fake))
        await h.deliver(SecurePayload(kind: .placeAdmit, place: PlacePayload(roomID: roomID, roster: roster)), from: maya)
        XCTAssertFalse(h.places.isInside)
    }

    func testHostLeavingHandsTheRoomOver() async {
        await hostWithMaya()
        await h.places.leave()
        XCTAssertFalse(h.places.isInside)
        XCTAssertEqual(h.transport.sentKinds(to: maya.peerID).last, .placeHandoff)
        guard let handoff = h.transport.sent.last(where: { $0.payload.kind == .placeHandoff })?.payload.place?.roster
        else { return XCTFail("no handoff") }
        XCTAssertEqual(handoff.hostID, maya.deviceID)
        XCTAssertEqual(h.places.mementos.count, 1, "the Room becomes a memento")
        XCTAssertEqual(h.transport.advertisedPlaces.last, .some(nil), "no longer advertised")
    }

    func testDontKeepAMemento() async {
        await hostWithMaya()
        h.places.setKeepMemento(false)
        await h.places.leave()
        XCTAssertTrue(h.places.mementos.isEmpty)
    }

    func testMemberTakesOverWhenHostVanishes() async {
        let theo = TestPeer(deviceID: "theo-device", name: "Theo")
        let roomID = UUID()
        await h.open(theo)
        await h.open(maya)
        await h.router.handle(.presence([PeerPresence(peerID: theo.peerID, name: "Theo", state: .connected,
                                                      latency: nil,
                                                      place: PlaceAdvert(roomID: roomID, name: "R", count: 2))]))
        await h.places.knock(on: h.places.nearby[0])
        let host = PlaceMember(deviceID: theo.deviceID, name: "Theo", publicKey: theo.publicKey)
        let me = PlaceMember(deviceID: h.identity.deviceID, name: "Me", publicKey: h.identity.publicKey)
        let other = PlaceMember(deviceID: maya.deviceID, name: "Maya", publicKey: maya.publicKey)
        let roster = PlaceRules.admitting(other, to: PlaceRules.admitting(me, to: PlaceRules.newRoom(id: roomID, name: "R", host: host)))
        await h.deliver(SecurePayload(kind: .placeAdmit, place: PlacePayload(roomID: roomID, roster: roster)), from: theo)
        XCTAssertTrue(h.places.isInside)

        await h.close(theo)
        await h.places.tick()
        h.clock.advance(PlaceRules.hostGrace + 1)
        await h.places.tick()
        XCTAssertTrue(h.places.isHost, "the longest-present member takes over")
        XCTAssertFalse(h.places.roster!.contains(theo.deviceID))
        XCTAssertEqual(h.transport.sentKinds(to: maya.peerID).last, .placeRoster)
    }
}

/// Live typing: only in direct chats, only from a pinned contact.
@MainActor
final class LiveTypingTests: XCTestCase {
    func testLiveDraftReachesTheUI() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        let ana = TestPeer(deviceID: "ana-device", name: "Ana")
        await h.befriend(ana)
        await h.deliver(SecurePayload(kind: .typing, isTyping: true, liveOn: true, liveDraft: "hel"), from: ana)
        XCTAssertEqual(h.ui.live.last?.0, ana.deviceID)
        XCTAssertEqual(h.ui.live.last?.1, true)
        XCTAssertEqual(h.ui.live.last?.2, "hel")
    }

    func testNoLiveFromStrangersOrInGroups() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        let stranger = TestPeer(deviceID: "stranger-device", name: "S")
        await h.open(stranger)
        await h.deliver(SecurePayload(kind: .typing, isTyping: true, liveOn: true, liveDraft: "x"), from: stranger)
        XCTAssertTrue(h.ui.live.isEmpty)
        let ana = TestPeer(deviceID: "ana-device", name: "Ana")
        await h.befriend(ana)
        await h.deliver(SecurePayload(kind: .typing, isTyping: true, conversationID: UUID(), liveOn: true,
                                      liveDraft: "x"), from: ana)
        XCTAssertTrue(h.ui.live.isEmpty)
    }

    func testSendLiveGoesToThePeer() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        let ana = TestPeer(deviceID: "ana-device", name: "Ana")
        guard let id = await h.befriend(ana) else { return XCTFail("no chat") }
        await h.service.sendLive(on: true, draft: "hi", in: id)
        let sent = h.transport.sent.last { $0.payload.kind == .typing }?.payload
        XCTAssertEqual(sent?.liveOn, true)
        XCTAssertEqual(sent?.liveDraft, "hi")
        await h.service.sendLive(on: false, draft: "secret", in: id)
        XCTAssertNil(h.transport.sent.last { $0.payload.kind == .typing }?.payload.liveDraft, "no draft once Live is off")
    }
}
