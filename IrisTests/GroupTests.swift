import XCTest

/// Several Macs, each a `Harness`, wired by delivering what each one's
/// fake transport sent to the Mac it was addressed to.
@MainActor
final class Mesh {
    var nodes: [Harness] = []
    var peers: [String: TestPeer] = [:]          // peerID → peer (as the others see it)
    var byPeerID: [String: Harness] = [:]

    func add(_ deviceID: String, _ name: String) throws -> Harness {
        let node = try Harness(deviceID: deviceID, name: name)
        let peer = TestPeer(identity: node.identity)
        nodes.append(node)
        peers[peer.peerID] = peer
        byPeerID[peer.peerID] = node
        return node
    }

    func peer(_ node: Harness) -> TestPeer { TestPeer(identity: node.identity) }

    /// Opens sessions between every pair and pins them (both sides tapped "chat").
    func befriendAll() async {
        for a in nodes { for b in nodes where a !== b { await a.open(peer(b)) } }
        for a in nodes { for b in nodes where a !== b { _ = await a.router.openChat(withPeer: peer(b).peerID) } }
        await pump()
    }

    func disconnect(_ x: Harness, _ y: Harness) async {
        await x.close(peer(y))
        await y.close(peer(x))
    }

    func connect(_ x: Harness, _ y: Harness) async {
        await x.open(peer(y))
        await y.open(peer(x))
        try? await Task.sleep(for: .milliseconds(50))
        await pump()
    }

    func pump(rounds: Int = 12) async {
        for _ in 0..<rounds {
            var moved = false
            for node in nodes {
                let outgoing = node.transport.sent
                node.transport.sent = []
                let from = peer(node)
                for item in outgoing {
                    guard let target = byPeerID[item.peerID],
                          target.transport.livePeers.contains(from.peerID) else { continue }
                    moved = true
                    await target.deliver(item.payload, from: from)
                }
            }
            try? await Task.sleep(for: .milliseconds(30))
            await settleAll()
            if !moved && nodes.allSatisfy({ $0.transport.sent.isEmpty }) { return }
        }
    }

    func settleAll() async { for node in nodes { await node.settle() } }

    func cleanUp() { nodes.forEach { $0.cleanUp() } }
}

@MainActor
final class GroupTests: XCTestCase {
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

    private func makeGroup() async throws -> UUID {
        let group = try ana.service.createGroup(title: "Weekend", members: [ben.identity.deviceID, cy.identity.deviceID])
        await mesh.pump()
        return group.id
    }

    func testCreateDeliversRosterAndMessagesFanOut() async throws {
        let id = try await makeGroup()
        for node in [ben!, cy!] {
            let group = try XCTUnwrap(node.service.conversation(id))
            XCTAssertTrue(group.isGroup)
            XCTAssertEqual(group.adminID, ana.identity.deviceID)
            XCTAssertEqual(group.epoch, 1)
            XCTAssertEqual(Set(group.memberIDs), Set([ana, ben, cy].map { $0!.identity.deviceID }))
        }
        let sent = try XCTUnwrap(ben.service.send(text: "hello all", whisper: false, in: id))
        await mesh.pump()
        XCTAssertEqual(ana.messages(in: id).filter { !$0.isSystem }.map(\.text), ["hello all"])
        XCTAssertEqual(cy.messages(in: id).filter { !$0.isSystem }.map(\.text), ["hello all"])
        XCTAssertEqual(sent.status, .delivered)
        XCTAssertEqual(ben.router.deliverySummary(for: sent.id).acked, 2)
    }

    func testSameOrderOnEveryMac() async throws {
        let id = try await makeGroup()
        for (i, node) in [ana!, ben!, cy!, ben!, ana!, cy!].enumerated() {
            node.service.send(text: "m\(i)", whisper: false, in: id)
        }
        await mesh.pump()
        let orders = [ana!, ben!, cy!].map { node in
            node.messages(in: id).filter { !$0.isSystem }.map(\.id)
        }
        XCTAssertEqual(orders[0].count, 6)
        XCTAssertEqual(orders[0], orders[1])
        XCTAssertEqual(orders[1], orders[2])
    }

    func testRemovedMemberReceivesNothingAfterEpochBump() async throws {
        let id = try await makeGroup()
        let group = try XCTUnwrap(ana.service.conversation(id))
        try ana.service.removeMember(cy.identity.deviceID, from: group)
        await mesh.pump()
        XCTAssertEqual(cy.service.conversation(id)?.removedSelf, true)
        XCTAssertTrue(cy.messages(in: id).contains { $0.systemEvent == "You were removed" })
        XCTAssertEqual(ben.service.conversation(id)?.epoch, 2)
        XCTAssertFalse(ben.service.isMember(cy.identity.deviceID, of: id))
        ben.service.send(text: "after", whisper: false, in: id)
        await mesh.pump()
        XCTAssertFalse(cy.messages(in: id).contains { $0.text == "after" })
        XCTAssertTrue(ana.messages(in: id).contains { $0.text == "after" })
        XCTAssertNil(cy.service.send(text: "still here?", whisper: false, in: id), "read-only")
    }

    func testOfflineMemberLearnsRemovalViaEpochSyncPause() async throws {
        let id = try await makeGroup()
        // Ben goes offline; Ana removes Cy; Ben, still at epoch 1, writes to the group.
        await mesh.disconnect(ana, ben)
        await mesh.disconnect(cy, ben)
        let group = try XCTUnwrap(ana.service.conversation(id))
        try ana.service.removeMember(cy.identity.deviceID, from: group)
        await mesh.pump()
        ben.service.send(text: "secret", whisper: false, in: id)
        await mesh.settleAll()
        // Ben meets Cy first: Cy reports epoch 2 (removed) — nothing in this group goes to Cy.
        await mesh.connect(ben, cy)
        try await Task.sleep(for: .milliseconds(400))
        await mesh.pump()
        XCTAssertFalse(cy.messages(in: id).contains { $0.text == "secret" })
        // Then the admin: Ben gets the epoch-2 roster, cancels Cy's row, sends to Ana.
        await mesh.connect(ben, ana)
        try await Task.sleep(for: .milliseconds(400))
        await mesh.pump()
        XCTAssertEqual(ben.service.conversation(id)?.epoch, 2)
        XCTAssertTrue(ana.messages(in: id).contains { $0.text == "secret" })
        XCTAssertFalse(cy.messages(in: id).contains { $0.text == "secret" })
        XCTAssertTrue(ben.router.pausedGroups.isEmpty)
    }

    func testEpochSyncTimeoutStillFlushes() async throws {
        let id = try await makeGroup()
        await mesh.disconnect(ben, cy)
        ben.service.send(text: "hi", whisper: false, in: id)
        // Cy's side never answers epochSync (we don't pump Cy's outgoing).
        await ben.open(mesh.peer(cy))
        try await Task.sleep(for: .milliseconds(400))
        await ben.settle()
        XCTAssertTrue(ben.transport.sent.contains { $0.payload.kind == .message && $0.peerID == mesh.peer(cy).peerID })
    }

    func testPeerWithoutGroupsGetsNoEpochSyncAndNeedsUpdate() async throws {
        let id = try await makeGroup()
        await mesh.disconnect(ben, cy)
        ben.transport.sent = []
        ben.service.send(text: "hi", whisper: false, in: id)
        var oldCy = mesh.peer(cy)
        oldCy.caps = ["ack", "verify"]
        await ben.open(oldCy)
        XCTAssertFalse(ben.transport.sent.contains { $0.payload.kind == .epochSync })
        XCTAssertTrue(ben.rows().contains { $0.recipientID == cy.identity.deviceID && $0.state == .needsUpdate })
    }

    func testLeaveReachesAdminAndAddMember() async throws {
        let id = try await makeGroup()
        try ben.service.leave(XCTUnwrap(ben.service.conversation(id)))
        await mesh.pump()
        XCTAssertEqual(ben.service.conversation(id)?.removedSelf, true)
        XCTAssertFalse(ana.service.isMember(ben.identity.deviceID, of: id))
        XCTAssertTrue(ana.messages(in: id).contains { $0.systemEvent == "Ben left" })
        XCTAssertTrue(cy.messages(in: id).contains { $0.systemEvent == "Ben was removed" })
        XCTAssertThrowsError(try ana.service.leave(XCTUnwrap(ana.service.conversation(id)))) {
            XCTAssertEqual($0 as? GroupError, .adminCannotLeave)
        }
        // Re-add Ben.
        try ana.service.addMember(ben.identity.deviceID, to: XCTUnwrap(ana.service.conversation(id)))
        await mesh.pump()
        XCTAssertTrue(cy.service.isMember(ben.identity.deviceID, of: id))
        XCTAssertEqual(cy.service.conversation(id)?.epoch, ana.service.conversation(id)?.epoch)
    }

    func testNonAdminCannotManageAndLimits() async throws {
        let id = try await makeGroup()
        let benCopy = try XCTUnwrap(ben.service.conversation(id))
        XCTAssertThrowsError(try ben.service.removeMember(cy.identity.deviceID, from: benCopy))
        XCTAssertThrowsError(try ben.service.addMember(ana.identity.deviceID, to: benCopy))
        XCTAssertThrowsError(try ana.service.createGroup(title: "x", members: ["stranger"])) {
            XCTAssertEqual($0 as? GroupError, .notAContact("stranger"))
        }
        XCTAssertThrowsError(try ana.service.createGroup(title: "x", members: (0..<8).map { "m\($0)" })) {
            XCTAssertEqual($0 as? GroupError, .tooManyMembers)
        }
    }

    func testRosterFromNonAdminRejected() async throws {
        let id = try await makeGroup()
        // Ben forges a roster that drops Cy.
        let forged = SecurePayload(kind: .roster, conversationID: id, epoch: 5,
                                   roster: RosterPayload(epoch: 5, title: "Mine", adminID: ben.identity.deviceID,
                                                         isRoom: false, durationSeconds: nil,
                                                         members: [RosterMember(deviceID: ben.identity.deviceID,
                                                                                publicKey: ben.identity.publicKey, name: "Ben"),
                                                                   RosterMember(deviceID: cy.identity.deviceID,
                                                                                publicKey: cy.identity.publicKey, name: "Cy")]))
        await cy.deliver(forged, from: mesh.peer(ben))
        XCTAssertEqual(cy.service.conversation(id)?.epoch, 1)
        XCTAssertEqual(cy.service.conversation(id)?.title, "Weekend")
    }

    func testIntroducedMemberAndArrivedLate() async throws {
        // Dee knows only Ana; Ana adds Dee — Ben learns Dee from the roster.
        let dee = try mesh.add("dee-device", "Dee")
        await ana.open(mesh.peer(dee)); await dee.open(mesh.peer(ana))
        _ = await ana.router.openChat(withPeer: mesh.peer(dee).peerID)
        _ = await dee.router.openChat(withPeer: mesh.peer(ana).peerID)
        let id = try await makeGroup()
        try ana.service.addMember(dee.identity.deviceID, to: XCTUnwrap(ana.service.conversation(id)))
        await mesh.pump()
        let introduced = try XCTUnwrap(ben.contact(dee.identity.deviceID))
        XCTAssertEqual(introduced.introducedBy, ana.identity.deviceID)
        XCTAssertTrue(introduced.isRequest)
        XCTAssertTrue(ben.messages(in: id).contains { $0.systemEvent?.contains("key vouched for by Ana") == true })

        // Dee and Ben meet: Dee's group message is accepted from the roster key.
        await mesh.connect(ben, dee)
        let fromDee = SecurePayload(kind: .message, text: "hi from dee", conversationID: id, lamport: 1)
        await ben.deliver(fromDee, from: mesh.peer(dee))
        let late = try XCTUnwrap(ben.messages(in: id).first { $0.text == "hi from dee" })
        XCTAssertTrue(late.arrivedLate, "lamport 1 is below what Ben already holds")
        // Dee's direct message goes to Requests.
        await ben.deliver(Harness.text("dm"), from: mesh.peer(dee))
        XCTAssertTrue(ben.service.requests().contains { $0.deviceID == dee.identity.deviceID })
    }

    func testRosterKeyDifferentFromPinBecomesPendingKey() async throws {
        // Ana believes Cy has a different key.
        let fakeCy = TestPeer(deviceID: cy.identity.deviceID, name: "Cy")
        let contact = try XCTUnwrap(ana.contact(cy.identity.deviceID))
        contact.pin(fakeCy.publicKey)
        _ = try await makeGroup()
        let benCy = try XCTUnwrap(ben.contact(cy.identity.deviceID))
        XCTAssertEqual(benCy.publicKey, cy.identity.publicKey, "roster never overrides a pin")
        XCTAssertEqual(benCy.pendingPublicKey, fakeCy.publicKey)
    }

    func testGroupNudgeAndTyping() async throws {
        let id = try await makeGroup()
        await ben.service.sendNudge(in: id)
        await ben.service.typingChanged("x", in: id)
        await mesh.pump()
        XCTAssertEqual(ana.ui.nudges, [ben.identity.deviceID])
        XCTAssertEqual(cy.ui.typing.map(\.0), [ben.identity.deviceID])
    }

    func testAcceptPendingKeyReissuesRoster() async throws {
        let id = try await makeGroup()
        let epoch = try XCTUnwrap(ana.service.conversation(id)?.epoch)
        let rekeyed = TestPeer(deviceID: cy.identity.deviceID, name: "Cy")
        await ana.open(rekeyed)
        ana.router.acceptPendingKey(deviceID: cy.identity.deviceID)
        XCTAssertEqual(ana.service.conversation(id)?.epoch, epoch + 1)
    }
}
