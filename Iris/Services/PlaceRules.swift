import Foundation

// The place Room (design: docs/designs/iris-v3.md). An open board for
// everyone at an event running Iris. A host lets newcomers in; posts go
// Mac to Mac, each sealed to its recipient, and are accepted only from
// members whose session key matches the roster. Nothing here touches the
// network or disk, so it is unit tested directly.

/// One Mac in a Room. `publicKey` is the room-scoped pin: being in a Room
/// never makes anyone a contact.
struct PlaceMember: Codable, Sendable, Equatable, Identifiable {
    let deviceID: String
    var name: String
    let publicKey: Data

    var id: String { deviceID }
}

/// Who is in a Room and who runs it. `members` is in join order, which
/// decides who takes over when the host goes.
struct PlaceRoster: Codable, Sendable, Equatable {
    static let maxMembers = 24

    let roomID: UUID
    var name: String
    var hostID: String
    /// Goes up by one per change; older rosters are ignored.
    var version: Int
    var members: [PlaceMember]
    /// Removed by a host: they can't knock again on this Room.
    var removed: [String] = []
    /// The host's "Let everyone in" switch.
    var letEveryoneIn = false

    func member(_ deviceID: String) -> PlaceMember? {
        members.first { $0.deviceID == deviceID }
    }

    func contains(_ deviceID: String) -> Bool { member(deviceID) != nil }

    var isFull: Bool { members.count >= Self.maxMembers }
    var host: PlaceMember? { member(hostID) }
}

/// One message on a Room's board.
struct PlacePost: Codable, Sendable, Equatable, Identifiable {
    let id: UUID
    let senderID: String
    let senderName: String
    let text: String
    let lamport: Int
    let sentAt: Date
    /// Set once the sender edits the post.
    var editedAt: Date? = nil

    /// The same post with new text.
    func edited(to text: String, at date: Date) -> PlacePost {
        PlacePost(id: id, senderID: senderID, senderName: senderName, text: text,
                  lamport: lamport, sentAt: sentAt, editedAt: date)
    }
}

/// What a place payload carries, by kind:
/// - `placeKnock`: `roomID`, `name` (the newcomer's)
/// - `placeAdmit`: `roster`, `posts` (recent history)
/// - `placeDeny`: `roomID`
/// - `placeRoster`, `placeHandoff`: `roster`
/// - `placePost`, `placeEdit`: `roomID`, `post` (an edit keeps the post's ID)
/// - `placeLeave`: `roomID`
struct PlacePayload: Codable, Sendable, Equatable {
    let roomID: UUID
    var name: String?
    var roster: PlaceRoster?
    var posts: [PlacePost]?
    var post: PlacePost?
}

/// A Room advertised on the network (Bonjour TXT), before anyone knocks.
struct PlaceAdvert: Codable, Sendable, Equatable, Hashable {
    let roomID: UUID
    let name: String
    let count: Int

    /// TXT keys: `room` (UUID), `rn` (name, ≤ 40 bytes), `rc` (members).
    var txt: [String: String] {
        ["room": roomID.uuidString, "rn": Self.clip(name, bytes: 40), "rc": String(count)]
    }

    init(roomID: UUID, name: String, count: Int) {
        self.roomID = roomID
        self.name = name
        self.count = count
    }

    init?(txt: [String: String]) {
        guard let raw = txt["room"], let roomID = UUID(uuidString: raw) else { return nil }
        self.init(roomID: roomID, name: txt["rn"].flatMap { $0.isEmpty ? nil : $0 } ?? "Room",
                  count: txt["rc"].flatMap(Int.init) ?? 1)
    }

    /// Cuts a string to at most `bytes` UTF-8 bytes on a character boundary.
    static func clip(_ text: String, bytes: Int) -> String {
        var out = ""
        for character in text {
            guard out.utf8.count + String(character).utf8.count <= bytes else { break }
            out.append(character)
        }
        return out
    }
}

enum PlaceRules {
    static let maxPostLength = 2000
    static let maxNameLength = 40
    /// Posts a newcomer receives on admission.
    static let historyLimit = 200
    /// …and at most this much text, so the admit fits in one frame.
    static let historyBytes = 250_000
    /// How long a host may be unreachable before the next member takes over.
    static let hostGrace: TimeInterval = 60
    /// How long every member may be unreachable before the Room becomes a memento.
    static let leaveGrace: TimeInterval = 60

    enum Admission: Equatable {
        case admit
        case alreadyIn
        case full
        case removed
    }

    static func admission(of deviceID: String, to roster: PlaceRoster) -> Admission {
        if roster.removed.contains(deviceID) { return .removed }
        if roster.contains(deviceID) { return .alreadyIn }
        if roster.isFull { return .full }
        return .admit
    }

    static func newRoom(id: UUID = UUID(), name: String, host: PlaceMember) -> PlaceRoster {
        PlaceRoster(roomID: id, name: cleanName(name, fallback: "\(host.name)'s Room"),
                    hostID: host.deviceID, version: 1, members: [host])
    }

    static func cleanName(_ name: String, fallback: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return PlaceAdvert.clip(trimmed.isEmpty ? fallback : trimmed, bytes: maxNameLength)
    }

    static func admitting(_ member: PlaceMember, to roster: PlaceRoster) -> PlaceRoster {
        guard admission(of: member.deviceID, to: roster) == .admit else { return roster }
        var next = roster
        next.members.append(member)
        next.version += 1
        return next
    }

    /// The host removes someone; they can't knock again.
    static func removing(_ deviceID: String, from roster: PlaceRoster) -> PlaceRoster {
        guard deviceID != roster.hostID else { return roster }
        var next = roster
        next.members.removeAll { $0.deviceID == deviceID }
        if !next.removed.contains(deviceID) { next.removed.append(deviceID) }
        next.version += 1
        return next
    }

    /// Someone leaves on their own; they may knock again later.
    static func leaving(_ deviceID: String, from roster: PlaceRoster) -> PlaceRoster {
        guard roster.contains(deviceID), deviceID != roster.hostID else { return roster }
        var next = roster
        next.members.removeAll { $0.deviceID == deviceID }
        next.version += 1
        return next
    }

    /// Who takes over from the host: the longest-present member who isn't
    /// the host or unreachable.
    static func successor(of roster: PlaceRoster, unreachable: Set<String> = []) -> String? {
        roster.members.first { $0.deviceID != roster.hostID && !unreachable.contains($0.deviceID) }?.deviceID
    }

    /// The roster after hosting passes to `deviceID`. A host who hands off
    /// on leaving is taken out of the Room in the same step.
    static func handingOff(_ roster: PlaceRoster, to deviceID: String, removingHost: Bool) -> PlaceRoster {
        guard roster.contains(deviceID) else { return roster }
        var next = roster
        if removingHost { next.members.removeAll { $0.deviceID == roster.hostID } }
        next.hostID = deviceID
        next.version += 1
        return next
    }

    /// Whether to take `incoming` over what this Mac holds. Rosters come
    /// from the current host, or from the member who took over from it
    /// (their own successor rule picked them), and only move forward.
    static func shouldAccept(_ incoming: PlaceRoster, over current: PlaceRoster, from senderID: String) -> Bool {
        guard incoming.roomID == current.roomID, incoming.version > current.version,
              incoming.contains(incoming.hostID), incoming.members.count <= PlaceRoster.maxMembers else { return false }
        if senderID == current.hostID { return true }
        // A takeover: the sender names itself host and is a member we know.
        return incoming.hostID == senderID && current.contains(senderID)
    }

    /// The most recent posts a newcomer gets: up to `historyLimit`, and no
    /// more than `historyBytes` of text.
    static func history(_ posts: [PlacePost]) -> [PlacePost] {
        var out: [PlacePost] = []
        var bytes = 0
        for post in posts.suffix(historyLimit).reversed() {
            bytes += post.text.utf8.count + post.senderName.utf8.count
            guard bytes <= historyBytes else { break }
            out.append(post)
        }
        return out.reversed()
    }

    /// Board order: Lamport number, then sender, then ID.
    static func ordered(_ posts: [PlacePost]) -> [PlacePost] {
        posts.sorted { ($0.lamport, $0.senderID, $0.id.uuidString) < ($1.lamport, $1.senderID, $1.id.uuidString) }
    }

    /// Adds posts not already present, in board order.
    static func merging(_ incoming: [PlacePost], into posts: [PlacePost]) -> [PlacePost] {
        let known = Set(posts.map(\.id))
        let fresh = incoming.filter { !known.contains($0.id) }
        guard !fresh.isEmpty else { return posts }
        return ordered(posts + fresh)
    }

    /// Text a post may carry: trimmed, non-empty, at most `maxPostLength`.
    static func validText(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxPostLength else { return nil }
        return trimmed
    }
}

/// Per-member flood control: 2 posts a second and 30 a minute.
struct PlaceRateLimiter {
    static let perSecond = 2
    static let perMinute = 30

    private var history: [String: [Date]] = [:]

    mutating func allow(_ senderID: String, at now: Date) -> Bool {
        var times = (history[senderID] ?? []).filter { now.timeIntervalSince($0) < 60 }
        let lastSecond = times.filter { now.timeIntervalSince($0) < 1 }.count
        guard lastSecond < Self.perSecond, times.count < Self.perMinute else {
            history[senderID] = times
            return false
        }
        times.append(now)
        history[senderID] = times
        return true
    }
}
