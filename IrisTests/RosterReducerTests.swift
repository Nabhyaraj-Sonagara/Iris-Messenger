import XCTest

final class RosterReducerTests: XCTestCase {
    let adminKey = Data(repeating: 1, count: 32)

    private func roster(epoch: Int = 2, admin: String = "admin", members: [String]) -> RosterPayload {
        RosterPayload(epoch: epoch, title: "G", adminID: admin, isRoom: false, durationSeconds: nil,
                      members: members.map { RosterMember(deviceID: $0, publicKey: Data(), name: $0) })
    }

    private func context(sender: String = "admin", key: Data? = nil, isContact: Bool = true, pinned: Data? = nil,
                         current: (Int, String, [String])? = nil) -> RosterContext {
        RosterContext(senderDeviceID: sender, senderSessionKey: key ?? adminKey, senderIsContact: isContact,
                      pinnedAdminKey: pinned, current: current.map { (epoch: $0.0, adminID: $0.1, memberIDs: $0.2) }, localDeviceID: "me")
    }

    func testRejectionsInOrder() {
        XCTAssertEqual(RosterReducer.apply(roster(members: ["admin", "me"]), context(isContact: false)),
                       .reject(.senderNotContact))
        XCTAssertEqual(RosterReducer.apply(roster(admin: "other", members: ["admin", "me"]), context()),
                       .reject(.senderNotAdmin))
        XCTAssertEqual(RosterReducer.apply(roster(admin: "x", members: ["x", "me"]),
                                           context(sender: "x", pinned: adminKey, current: (1, "admin", ["admin", "me"]))),
                       .reject(.adminChanged))
        XCTAssertEqual(RosterReducer.apply(roster(members: ["admin", "me"]),
                                           context(key: Data(repeating: 9, count: 32), pinned: adminKey,
                                                   current: (1, "admin", ["admin", "me"]))),
                       .reject(.wrongAdminKey))
        XCTAssertEqual(RosterReducer.apply(roster(members: ["admin", "me"]),
                                           context(pinned: nil, current: (1, "admin", ["admin", "me"]))),
                       .reject(.wrongAdminKey))
        XCTAssertEqual(RosterReducer.apply(roster(epoch: 1, members: ["admin", "me"]),
                                           context(pinned: adminKey, current: (1, "admin", ["admin", "me"]))),
                       .reject(.staleEpoch))
        XCTAssertEqual(RosterReducer.apply(roster(members: ["admin", "me"] + (1...7).map { "m\($0)" }), context()),
                       .reject(.tooManyMembers))
        XCTAssertEqual(RosterReducer.apply(roster(members: ["admin", "b"]), context()),
                       .reject(.localDeviceMissing))
    }

    func testCreateUpdateAndRemovedSelf() {
        XCTAssertEqual(RosterReducer.apply(roster(members: ["admin", "me", "b"]), context()), .create)
        XCTAssertEqual(RosterReducer.apply(roster(epoch: 3, members: ["admin", "me", "c"]),
                                           context(pinned: adminKey, current: (2, "admin", ["admin", "me", "b"]))),
                       .update(added: ["c"], removed: ["b"]))
        XCTAssertEqual(RosterReducer.apply(roster(epoch: 3, members: ["admin", "b"]),
                                           context(pinned: adminKey, current: (2, "admin", ["admin", "me", "b"]))),
                       .removedSelf)
    }
}
