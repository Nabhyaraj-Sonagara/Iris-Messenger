import XCTest

@MainActor
final class FakeChat: ChatActions {
    var calls: [String] = []
    func sendNudge(in conversationID: UUID, all: Bool) { calls.append("nudge\(all ? "-all" : "")") }
    func sendWhisper(_ text: String, in conversationID: UUID) { calls.append("whisper:\(text)") }
    func createGroup(title: String, members: [String]) throws -> Conversation {
        calls.append("group")
        return Conversation(id: UUID(), kind: .group, memberIDs: members)
    }
    func addMember(_ deviceID: String, to conversationID: UUID) { calls.append("add:\(deviceID)") }
    func removeMember(_ deviceID: String, from conversationID: UUID) { calls.append("remove:\(deviceID)") }
    func leave(_ conversationID: UUID) { calls.append("leave") }
    func endRoom(_ conversationID: UUID) { calls.append("endRoom") }
}

@MainActor
final class FakeTrust: TrustActions {
    var calls: [String] = []
    func acceptPendingKey(deviceID: String) { calls.append("acceptKey:\(deviceID)") }
    func keepOldKey(deviceID: String) { calls.append("keepKey:\(deviceID)") }
    func acceptRequest(deviceID: String) { calls.append("accept:\(deviceID)") }
    func declineRequest(deviceID: String) { calls.append("decline:\(deviceID)") }
}

@MainActor
final class FakeUpdates: UpdateChecking {
    var checks = 0
    func checkForUpdates() { checks += 1 }
}

@MainActor
final class CommandRegistryTests: XCTestCase {
    var chat: FakeChat!
    var trust: FakeTrust!
    var updates: FakeUpdates!
    var contacts: [Contact] = []

    override func setUp() async throws {
        chat = FakeChat()
        trust = FakeTrust()
        updates = FakeUpdates()
        let ana = Contact(deviceID: "ana", publicKey: Data(repeating: 1, count: 32), deviceName: "Ana")
        let anabel = Contact(deviceID: "anabel", publicKey: Data(repeating: 2, count: 32), deviceName: "Anabel")
        let ben = Contact(deviceID: "ben", publicKey: Data(repeating: 3, count: 32), deviceName: "Ben")
        let stranger = Contact(deviceID: "zed", publicKey: Data(repeating: 4, count: 32), deviceName: "Zed", isRequest: true)
        contacts = [ana, anabel, ben, stranger]
    }

    private var services: AppServices {
        let list = contacts
        return AppServices(chat: chat, trust: trust, updates: updates, contacts: { list })
    }

    private func command(_ id: String) -> Command { CommandRegistry.all.first { $0.id == id }! }

    private func run(_ line: String, _ context: CommandContext) -> CommandEffect {
        let parsed = CommandRegistry.parse(line)!
        return CommandRegistry.run(parsed.0, argument: parsed.1, context: context)
    }

    private func direct(online: Bool = true, pending: Bool = false, verified: Bool = false) -> CommandContext {
        var context = CommandContext(services: services)
        context.conversation = Conversation(id: UUID(), kind: .direct, memberIDs: ["me", "ana"])
        context.contact = contacts[0]
        if pending { contacts[0].pendingPublicKey = Data(repeating: 9, count: 32) }
        context.peerOnline = online
        context.sessionPeerID = online ? "peer-ana" : nil
        context.verifyDone = verified
        return context
    }

    private func group(admin: Bool, online: Bool = true) -> CommandContext {
        var context = CommandContext(services: services)
        context.conversation = Conversation(id: UUID(), kind: .group, adminID: admin ? "me" : "ana",
                                            memberIDs: ["me", "ana", "ben"])
        context.isAdmin = admin
        context.anyMemberOnline = online
        return context
    }

    private var empty: CommandContext { CommandContext(services: services) }

    // MARK: Matching

    func testSubsequenceMatchAndRanking() {
        XCTAssertEqual(CommandRegistry.matchStart("ndg", in: "Nudge"), 0)
        XCTAssertEqual(CommandRegistry.matchStart("dge", in: "Nudge"), 2)
        XCTAssertNil(CommandRegistry.matchStart("xyz", in: "Nudge"))
        XCTAssertEqual(CommandRegistry.matchStart("", in: "Nudge"), 0)
        XCTAssertEqual(CommandRegistry.match("nudge").first?.id, "nudge")
        XCTAssertEqual(CommandRegistry.match("/radar").first?.id, "radar")
        // Keywords count: "poke" finds Nudge.
        XCTAssertEqual(CommandRegistry.match("poke").first?.id, "nudge")
        // "upd" starts both /send's "upload" keyword and /updates' "update":
        // same start, so the shorter title ("Send a File") wins.
        XCTAssertEqual(CommandRegistry.match("upd").map(\.id).prefix(2), ["send", "updates"])
        XCTAssertEqual(CommandRegistry.match("updat").first?.id, "updates")
        // Same start: the shorter title wins ("Radar" before longer titles matching "r" at 0).
        XCTAssertEqual(CommandRegistry.match("r").first?.id, "radar")
        XCTAssertTrue(CommandRegistry.match("qqqq").isEmpty)
    }

    func testParse() throws {
        let parsed = try XCTUnwrap(CommandRegistry.parse("/whisper  hello there"))
        XCTAssertEqual(parsed.0.id, "whisper")
        XCTAssertEqual(parsed.1, "hello there")
        XCTAssertNil(CommandRegistry.parse("hello"))
        XCTAssertNil(CommandRegistry.parse("/notacommand x"))
        XCTAssertEqual(CommandRegistry.parse("/NUDGE")?.0.id, "nudge")
    }

    func testDurationGrammar() {
        XCTAssertEqual(CommandRegistry.parseDuration(""), .none)
        XCTAssertEqual(CommandRegistry.parseDuration("30m"), .seconds(1800))
        XCTAssertEqual(CommandRegistry.parseDuration("90m"), .seconds(5400))
        XCTAssertEqual(CommandRegistry.parseDuration("2h"), .seconds(7200))
        XCTAssertEqual(CommandRegistry.parseDuration("5m"), .seconds(300))
        XCTAssertEqual(CommandRegistry.parseDuration("12h"), .seconds(43200))
        XCTAssertEqual(CommandRegistry.parseDuration("4m"), .invalid)
        XCTAssertEqual(CommandRegistry.parseDuration("13h"), .invalid)
        XCTAssertEqual(CommandRegistry.parseDuration("1h30m"), .invalid)
        XCTAssertEqual(CommandRegistry.parseDuration("abc"), .invalid)
        XCTAssertEqual(CommandRegistry.parseDuration("0m"), .invalid)
    }

    func testTargetResolution() {
        let context = direct()
        XCTAssertEqual(CommandRegistry.resolveTarget("", context: context), .contact("ana"))
        XCTAssertEqual(CommandRegistry.resolveTarget("Ana", context: context), .contact("ana"), "exact name wins")
        XCTAssertEqual(CommandRegistry.resolveTarget("bn", context: context), .contact("ben"))
        XCTAssertEqual(CommandRegistry.resolveTarget("an", context: context), .ambiguous)
        XCTAssertEqual(CommandRegistry.resolveTarget("zzz", context: context), .missing)
        XCTAssertEqual(CommandRegistry.resolveTarget("zed", context: context), .missing, "requests are separate")
        XCTAssertEqual(CommandRegistry.resolveTarget("zed", context: context, requests: true), .contact("zed"))
        XCTAssertEqual(CommandRegistry.resolveTarget("", context: empty), .missing)
    }

    // MARK: Availability table and effects

    func testNudge() {
        XCTAssertEqual(run("/nudge", empty), .showError(CommandRegistry.needChat))
        XCTAssertEqual(run("/nudge", direct(online: false)), .showError("They're offline"))
        XCTAssertEqual(run("/nudge", direct()), .none)
        XCTAssertEqual(run("/nudge @all", group(admin: false)), .none)
        XCTAssertEqual(run("/nudge @all", group(admin: false, online: false)), .showError("No one in this group is online"))
        XCTAssertEqual(chat.calls, ["nudge", "nudge-all"])
    }

    func testWhisperAndSend() {
        XCTAssertEqual(run("/whisper hi", empty), .showError(CommandRegistry.needChat))
        XCTAssertEqual(run("/whisper", direct()), .showError("Type the whisper after /whisper"))
        XCTAssertEqual(run("/whisper psst", direct()), .none)
        XCTAssertEqual(chat.calls, ["whisper:psst"])
        XCTAssertEqual(run("/send", direct()), .openSheet(.filePicker))
        XCTAssertEqual(run("/send", empty), .showError(CommandRegistry.needChat))
    }

    func testGroupMembersAndLeave() {
        XCTAssertEqual(run("/group", empty), .openSheet(.groupComposer))
        XCTAssertEqual(run("/members add Ben", direct()), .showError(CommandRegistry.needGroup))
        XCTAssertEqual(run("/members add Ben", group(admin: false)), .showError(CommandRegistry.adminOnly))
        XCTAssertEqual(run("/members add Ben", group(admin: true)), .none)
        XCTAssertEqual(run("/members remove bn", group(admin: true)), .none)
        XCTAssertEqual(run("/members add an", group(admin: true)), .openSheet(.chooseContact(commandID: "members-add")))
        XCTAssertEqual(run("/members wave Ben", group(admin: true)),
                       .showError("Use /members add <name> or /members remove <name>"))
        XCTAssertEqual(chat.calls, ["add:ben", "remove:ben"])
        XCTAssertEqual(run("/leave", group(admin: true)), .showError("The admin can't leave the group"))
        XCTAssertEqual(run("/leave", empty), .showError(CommandRegistry.needGroup))
        XCTAssertEqual(run("/leave", group(admin: false)), .none)
        XCTAssertEqual(chat.calls.last, "leave")
    }

    func testRoom() {
        XCTAssertEqual(run("/room", empty), .openSheet(.roomComposer(durationSeconds: nil)))
        XCTAssertEqual(run("/room 30m", empty), .openSheet(.roomComposer(durationSeconds: 1800)))
        XCTAssertEqual(run("/room 1h30m", empty), .showError("Use a duration like 30m or 2h (5m to 12h)"))
        XCTAssertEqual(run("/room end", empty), .showError("Only the room's creator can end it"))
        var inRoom = empty
        inRoom.roomID = UUID()
        XCTAssertEqual(run("/room end", inRoom), .showError("Only the room's creator can end it"))
        inRoom.isRoomCreator = true
        XCTAssertEqual(run("/room end", inRoom), .none)
        XCTAssertEqual(chat.calls, ["endRoom"])
    }

    func testVerifyAndKey() {
        XCTAssertEqual(run("/verify", empty), .showError("Open a direct chat first"))
        XCTAssertEqual(run("/verify", group(admin: true)), .showError("Open a direct chat first"))
        XCTAssertEqual(run("/verify", direct(online: false)), .showError("Both Macs must be connected"))
        XCTAssertEqual(run("/verify", direct()), .openSheet(.verify(peerID: "peer-ana")))
        XCTAssertEqual(run("/key accept", direct()), .showError("No pending key here"))
        XCTAssertEqual(run("/key accept", direct(pending: true)), .showError("Run /verify first"))
        XCTAssertEqual(run("/key accept", direct(pending: true, verified: true)), .none)
        XCTAssertEqual(run("/key keep", direct(pending: true, verified: true)), .none)
        XCTAssertEqual(run("/key maybe", direct(pending: true, verified: true)), .showError("Use /key accept or /key keep"))
        XCTAssertEqual(trust.calls, ["acceptKey:ana", "keepKey:ana"])
    }

    func testRequests() {
        XCTAssertEqual(run("/requests", empty), .openSheet(.requests))
        XCTAssertEqual(run("/requests accept zed", empty), .showError("There are no requests"))
        var withRequests = empty
        withRequests.hasRequests = true
        XCTAssertEqual(run("/requests accept zed", withRequests), .none)
        XCTAssertEqual(run("/requests decline zed", withRequests), .none)
        XCTAssertEqual(run("/requests accept nobody", withRequests), .openSheet(.requests))
        XCTAssertEqual(run("/requests maybe", withRequests),
                       .showError("Use /requests accept <name> or /requests decline <name>"))
        XCTAssertEqual(trust.calls, ["accept:zed", "decline:zed"])
    }

    func testRadarUpdatesSettings() {
        XCTAssertEqual(run("/radar", empty), .setSidebarMode(.radar))
        XCTAssertEqual(run("/updates", empty), .none)
        XCTAssertEqual(updates.checks, 1)
        XCTAssertEqual(run("/settings", empty), .openSheet(.settings))
    }

    func testEveryCommandHasAUniqueSlashAndSheetIDs() {
        let slashes = CommandRegistry.all.compactMap(\.slash)
        XCTAssertEqual(Set(slashes).count, slashes.count)
        XCTAssertEqual(slashes.count, 13)
        let sheets: [Sheet] = [.filePicker, .groupComposer, .roomComposer(durationSeconds: 60), .verify(peerID: "p"),
                               .requests, .settings, .chooseContact(commandID: "c")]
        XCTAssertEqual(Set(sheets.map(\.id)).count, sheets.count)
        XCTAssertTrue(command("radar").isAvailable(empty))
        XCTAssertFalse(command("leave").isAvailable(empty))
    }
}
