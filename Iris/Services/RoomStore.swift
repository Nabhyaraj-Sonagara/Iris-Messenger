import Foundation
import Observation

struct RoomMessage: Identifiable, Equatable {
    let id: UUID
    let senderID: String
    let text: String
    let lamport: Int
    var timestamp: Date
    /// A send that found no session for at least one member.
    var notDelivered = false
}

/// A temporary conversation held in memory only (Technical Plan §9).
struct Room: Identifiable, Equatable {
    let id: UUID
    let creatorID: String
    var title: String
    /// Includes this Mac. Each key is a room-scoped pin.
    var members: [RosterMember]
    /// `nil` = until the creator ends it or leaves.
    let endsAt: Date?
    var messages: [RoomMessage] = []
    var lamport = 0
    /// When the session to the creator was last seen gone (30 s rule).
    var creatorGoneSince: Date?
    /// When this Mac created or received it (countdown ring).
    var startedAt = Date()

    func member(_ deviceID: String) -> RosterMember? {
        members.first { $0.deviceID == deviceID }
    }
}

/// Rooms live here and nowhere else: nothing is `@Model`, nothing touches disk.
@MainActor
@Observable
final class RoomStore {
    static let creatorGrace: TimeInterval = 30

    private(set) var rooms: [UUID: Room] = [:]

    var sortedRooms: [Room] { rooms.values.sorted { $0.id.uuidString < $1.id.uuidString } }

    func insert(_ room: Room) {
        rooms[room.id] = room
    }

    func updateMembers(_ members: [RosterMember], title: String, in id: UUID) {
        rooms[id]?.members = members
        rooms[id]?.title = title
    }

    /// Appends with the room's Lamport rule; returns the stored message.
    @discardableResult
    func append(text: String, from senderID: String, id: UUID = UUID(), lamport: Int? = nil,
                to roomID: UUID, now: Date) -> RoomMessage? {
        guard var room = rooms[roomID] else { return nil }
        guard !room.messages.contains(where: { $0.id == id }) else { return nil }
        let number = lamport ?? (room.lamport + 1)
        room.lamport = max(room.lamport, number)
        let message = RoomMessage(id: id, senderID: senderID, text: text, lamport: number, timestamp: now)
        room.messages.append(message)
        room.messages.sort { ($0.lamport, $0.senderID, $0.id.uuidString) < ($1.lamport, $1.senderID, $1.id.uuidString) }
        rooms[roomID] = room
        return message
    }

    func markNotDelivered(_ messageID: UUID, in roomID: UUID) {
        guard let index = rooms[roomID]?.messages.firstIndex(where: { $0.id == messageID }) else { return }
        rooms[roomID]?.messages[index].notDelivered = true
    }

    @discardableResult
    func end(_ id: UUID) -> Room? {
        rooms.removeValue(forKey: id)
    }

    func removeAll() {
        rooms = [:]
    }

    /// Ends rooms whose time is up, or whose creator has been unreachable
    /// for 30 s. Returns the ended room IDs.
    @discardableResult
    func tick(now: Date, localDeviceID: String, isCreatorConnected: (Room) -> Bool) -> [UUID] {
        var ended: [UUID] = []
        for (id, room) in rooms {
            if let endsAt = room.endsAt, now >= endsAt {
                ended.append(id)
                continue
            }
            guard room.creatorID != localDeviceID else { continue }
            if isCreatorConnected(room) {
                if room.creatorGoneSince != nil { rooms[id]?.creatorGoneSince = nil }
            } else if let since = room.creatorGoneSince {
                if now.timeIntervalSince(since) >= Self.creatorGrace { ended.append(id) }
            } else {
                rooms[id]?.creatorGoneSince = now
            }
        }
        for id in ended { rooms[id] = nil }
        return ended
    }
}
