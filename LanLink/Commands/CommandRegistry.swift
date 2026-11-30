import Foundation

enum SidebarMode: String, CaseIterable, Sendable {
    case list, radar
}

/// Sheets a command can ask the UI to show.
enum Sheet: Identifiable, Equatable {
    case filePicker
    case groupComposer
    case roomComposer(durationSeconds: Int?)
    case verify(peerID: String)
    case requests
    case settings
    case chooseContact(commandID: String)

    var id: String {
        switch self {
        case .filePicker: return "filePicker"
        case .groupComposer: return "groupComposer"
        case .roomComposer(let seconds): return "roomComposer-\(seconds ?? 0)"
        case .verify(let peerID): return "verify-\(peerID)"
        case .requests: return "requests"
        case .settings: return "settings"
        case .chooseContact(let id): return "choose-\(id)"
        }
    }
}

/// What running a command asks the UI to do. Commands never touch views.
enum CommandEffect: Equatable {
    case none
    case showError(String)
    case openSheet(Sheet)
    case selectConversation(UUID)
    case setSidebarMode(SidebarMode)
}

/// Everything a command may look at.
@MainActor
struct CommandContext {
    /// The open persisted conversation, if any.
    var conversation: Conversation?
    /// Its contact, for direct chats.
    var contact: Contact?
    /// This Mac is the open group's admin.
    var isAdmin = false
    /// A pinned session to the open direct contact exists.
    var peerOnline = false
    /// Any other member of the open group is online.
    var anyMemberOnline = false
    /// The open room, if a room is open instead of a conversation.
    var roomID: UUID?
    var isRoomCreator = false
    /// The live session's peer ID for the open direct chat or request.
    var sessionPeerID: String?
    /// The verify run with that session has finished with matching codes.
    var verifyDone = false
    /// Whether any request exists.
    var hasRequests = false
    let services: AppServices
}

@MainActor
struct Command: Identifiable {
    let id: String
    let title: String
    let keywords: [String]
    /// The word after "/", if the command has a slash form.
    let slash: String?
    /// `nil` when available, else why not.
    let unavailableReason: (CommandContext) -> String?
    let run: (CommandContext, _ argument: String) -> CommandEffect

    func isAvailable(_ context: CommandContext) -> Bool { unavailableReason(context) == nil }
}

/// The command table (Technical Plan §10, design item 43).
@MainActor
enum CommandRegistry {

    static let minRoomSeconds = 5 * 60
    static let maxRoomSeconds = 12 * 3600

    // MARK: Matching

    /// Case-insensitive subsequence match. Returns where the match starts,
    /// or `nil` if `query` is not a subsequence of `text`.
    static func matchStart(_ query: String, in text: String) -> Int? {
        let q = Array(query.lowercased().filter { !$0.isWhitespace })
        guard !q.isEmpty else { return 0 }
        let t = Array(text.lowercased())
        var qi = 0
        var start: Int?
        for (ti, ch) in t.enumerated() where ch == q[qi] {
            if start == nil { start = ti }
            qi += 1
            if qi == q.count { return start }
        }
        return nil
    }

    /// Commands matching `query` on title or any keyword (or the slash word),
    /// ranked by earliest match start, then title length.
    static func match(_ query: String, in commands: [Command] = all) -> [Command] {
        let trimmed = query.hasPrefix("/") ? String(query.dropFirst()) : query
        let scored: [(Command, Int)] = commands.compactMap { command in
            let fields = [command.title] + command.keywords + [command.slash].compactMap { $0 }
            let starts = fields.compactMap { matchStart(trimmed, in: $0) }
            guard let best = starts.min() else { return nil }
            return (command, best)
        }
        return scored.sorted {
            if $0.1 != $1.1 { return $0.1 < $1.1 }
            return $0.0.title.count < $1.0.title.count
        }.map(\.0)
    }

    /// Splits "/whisper hello there" into the command and "hello there".
    static func parse(_ line: String, in commands: [Command] = all) -> (Command, String)? {
        guard line.hasPrefix("/") else { return nil }
        let body = line.dropFirst()
        let word = body.prefix { !$0.isWhitespace }.lowercased()
        let argument = body.dropFirst(word.count).trimmingCharacters(in: .whitespaces)
        guard let command = commands.first(where: { $0.slash == word }) else { return nil }
        return (command, argument)
    }

    /// Runs a command if available; otherwise reports why not.
    static func run(_ command: Command, argument: String, context: CommandContext) -> CommandEffect {
        if let reason = command.unavailableReason(context) { return .showError(reason) }
        return command.run(context, argument)
    }

    // MARK: Duration and targets

    enum DurationResult: Equatable {
        case none
        case seconds(Int)
        case invalid
    }

    /// `<n>m` or `<n>h`, one unit only, 5 minutes to 12 hours. Empty = no limit.
    static func parseDuration(_ text: String) -> DurationResult {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !trimmed.isEmpty else { return .none }
        guard let unit = trimmed.last, unit == "m" || unit == "h",
              let value = Int(trimmed.dropLast()), value > 0 else { return .invalid }
        let seconds = value * (unit == "m" ? 60 : 3600)
        guard seconds >= minRoomSeconds, seconds <= maxRoomSeconds else { return .invalid }
        return .seconds(seconds)
    }

    enum Target: Equatable {
        case contact(String)          // device ID
        case ambiguous
        case missing
    }

    /// `name` against contacts' display names; empty → the open chat's contact.
    static func resolveTarget(_ name: String, context: CommandContext,
                              requests: Bool = false) -> Target {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            if let contact = context.contact, contact.isRequest == requests { return .contact(contact.deviceID) }
            return .missing
        }
        let pool = context.services.contacts().filter { $0.isRequest == requests }
        if let exact = pool.filter({ $0.displayName.lowercased() == trimmed.lowercased() }).first,
           pool.filter({ $0.displayName.lowercased() == trimmed.lowercased() }).count == 1 {
            return .contact(exact.deviceID)
        }
        let hits = pool.filter { matchStart(trimmed, in: $0.displayName) != nil }
        switch hits.count {
        case 0: return .missing
        case 1: return .contact(hits[0].deviceID)
        default: return .ambiguous
        }
    }

    // MARK: The table

    static let needChat = "Open a chat first"
    static let needGroup = "Open a group first"
    static let adminOnly = "Only the group admin can do this"

    static var all: [Command] {
        [
            Command(id: "nudge", title: "Nudge", keywords: ["poke", "attention", "@all"], slash: "nudge",
                    unavailableReason: { ctx in
                        guard let conversation = ctx.conversation else { return needChat }
                        if conversation.isGroup { return ctx.anyMemberOnline ? nil : "No one in this group is online" }
                        return ctx.peerOnline ? nil : "They're offline"
                    },
                    run: { ctx, argument in
                        guard let conversation = ctx.conversation else { return .none }
                        ctx.services.chat.sendNudge(in: conversation.id, all: argument.contains("@all"))
                        return .none
                    }),
            Command(id: "whisper", title: "Whisper", keywords: ["secret", "blur"], slash: "whisper",
                    unavailableReason: { ctx in ctx.conversation == nil ? needChat : nil },
                    run: { ctx, argument in
                        guard let conversation = ctx.conversation else { return .none }
                        guard !argument.isEmpty else { return .showError("Type the whisper after /whisper") }
                        ctx.services.chat.sendWhisper(argument, in: conversation.id)
                        return .none
                    }),
            Command(id: "send", title: "Send a File", keywords: ["file", "attach", "upload"], slash: "send",
                    unavailableReason: { ctx in ctx.conversation == nil ? needChat : nil },
                    run: { _, _ in .openSheet(.filePicker) }),
            Command(id: "group", title: "New Group", keywords: ["create", "chat"], slash: "group",
                    unavailableReason: { _ in nil },
                    run: { _, _ in .openSheet(.groupComposer) }),
            Command(id: "members", title: "Add or Remove Members", keywords: ["add", "remove", "kick"], slash: "members",
                    unavailableReason: { ctx in
                        guard ctx.conversation?.isGroup == true else { return needGroup }
                        return ctx.isAdmin ? nil : adminOnly
                    },
                    run: { ctx, argument in
                        guard let group = ctx.conversation else { return .none }
                        let parts = argument.split(separator: " ", maxSplits: 1).map(String.init)
                        guard let verb = parts.first?.lowercased(), verb == "add" || verb == "remove" else {
                            return .showError("Use /members add <name> or /members remove <name>")
                        }
                        guard parts.count == 2, case .contact(let deviceID) = resolveTarget(parts[1], context: ctx) else {
                            return .openSheet(.chooseContact(commandID: "members-\(verb)"))
                        }
                        if verb == "add" {
                            ctx.services.chat.addMember(deviceID, to: group.id)
                        } else {
                            ctx.services.chat.removeMember(deviceID, from: group.id)
                        }
                        return .none
                    }),
            Command(id: "leave", title: "Leave Group", keywords: ["quit", "exit"], slash: "leave",
                    unavailableReason: { ctx in
                        guard ctx.conversation?.isGroup == true else { return needGroup }
                        return ctx.isAdmin ? "The admin can't leave the group" : nil
                    },
                    run: { ctx, _ in
                        if let group = ctx.conversation { ctx.services.chat.leave(group.id) }
                        return .none
                    }),
            Command(id: "room", title: "Start a Room", keywords: ["ephemeral", "temporary", "end"], slash: "room",
                    unavailableReason: { _ in nil },
                    run: { ctx, argument in
                        if argument.lowercased() == "end" {
                            guard let room = ctx.roomID, ctx.isRoomCreator else {
                                return .showError("Only the room's creator can end it")
                            }
                            ctx.services.chat.endRoom(room)
                            return .none
                        }
                        switch parseDuration(argument) {
                        case .none: return .openSheet(.roomComposer(durationSeconds: nil))
                        case .seconds(let seconds): return .openSheet(.roomComposer(durationSeconds: seconds))
                        case .invalid: return .showError("Use a duration like 30m or 2h (5m to 12h)")
                        }
                    }),
            Command(id: "verify", title: "Verify Safety Code", keywords: ["emoji", "key", "trust"], slash: "verify",
                    unavailableReason: { ctx in
                        guard ctx.contact != nil, ctx.conversation?.isGroup != true else { return "Open a direct chat first" }
                        return ctx.sessionPeerID == nil ? "Both Macs must be connected" : nil
                    },
                    run: { ctx, _ in
                        guard let peerID = ctx.sessionPeerID else { return .none }
                        return .openSheet(.verify(peerID: peerID))
                    }),
            Command(id: "key", title: "Accept or Keep Key", keywords: ["accept", "keep", "pending"], slash: "key",
                    unavailableReason: { ctx in
                        guard ctx.contact?.pendingPublicKey != nil else { return "No pending key here" }
                        return ctx.verifyDone ? nil : "Run /verify first"
                    },
                    run: { ctx, argument in
                        guard let contact = ctx.contact else { return .none }
                        switch argument.lowercased() {
                        case "accept": ctx.services.trust.acceptPendingKey(deviceID: contact.deviceID)
                        case "keep": ctx.services.trust.keepOldKey(deviceID: contact.deviceID)
                        default: return .showError("Use /key accept or /key keep")
                        }
                        return .none
                    }),
            Command(id: "requests", title: "Requests", keywords: ["strangers", "accept", "decline"], slash: "requests",
                    unavailableReason: { _ in nil },
                    run: { ctx, argument in
                        let parts = argument.split(separator: " ", maxSplits: 1).map(String.init)
                        guard let verb = parts.first?.lowercased() else { return .openSheet(.requests) }
                        guard verb == "accept" || verb == "decline" else {
                            return .showError("Use /requests accept <name> or /requests decline <name>")
                        }
                        guard ctx.hasRequests else { return .showError("There are no requests") }
                        guard case .contact(let deviceID) = resolveTarget(parts.count == 2 ? parts[1] : "",
                                                                          context: ctx, requests: true) else {
                            return .openSheet(.requests)
                        }
                        if verb == "accept" {
                            ctx.services.trust.acceptRequest(deviceID: deviceID)
                        } else {
                            ctx.services.trust.declineRequest(deviceID: deviceID)
                        }
                        return .none
                    }),
            Command(id: "radar", title: "Radar", keywords: ["map", "nearby", "sidebar"], slash: "radar",
                    unavailableReason: { _ in nil },
                    run: { _, _ in .setSidebarMode(.radar) }),
            Command(id: "updates", title: "Check for Updates", keywords: ["update", "version", "sparkle"], slash: "updates",
                    unavailableReason: { _ in nil },
                    run: { ctx, _ in
                        ctx.services.updates.checkForUpdates()
                        return .none
                    }),
            Command(id: "settings", title: "Settings", keywords: ["preferences", "theme"], slash: "settings",
                    unavailableReason: { _ in nil },
                    run: { _, _ in .openSheet(.settings) })
        ]
    }
}
