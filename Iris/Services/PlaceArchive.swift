import Foundation

/// A Room as this Mac remembers it: live while you're in it, a read-only
/// memento after you leave.
struct PlaceRecord: Codable, Sendable, Equatable, Identifiable {
    let roomID: UUID
    var name: String
    var hostName: String
    var joinedAt: Date
    /// Set when you leave; the Room is then a memento.
    var leftAt: Date?
    /// Everyone who was in the Room while you were, by name.
    var people: [String]
    var posts: [PlacePost]
    var keepMemento = true

    var id: UUID { roomID }
    var isMemento: Bool { leftAt != nil }
}

/// Rooms on disk, one JSON file each under `Iris/Places`. Saved as posts
/// arrive, so a crash or quit doesn't lose an event. JSON rather than
/// SwiftData: Rooms never mix with contacts or chats, and a file per Room
/// can't be damaged by a schema migration.
struct PlaceArchive: Sendable {
    let directory: URL

    init(paths: AppPaths) {
        directory = paths.base.appendingPathComponent("Iris/Places", isDirectory: true)
    }

    init(directory: URL) {
        self.directory = directory
    }

    private func url(for roomID: UUID) -> URL {
        directory.appendingPathComponent("\(roomID.uuidString).json")
    }

    func save(_ record: PlaceRecord) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            try encoder.encode(record).write(to: url(for: record.roomID), options: .atomic)
        } catch {
            // A failed save is retried on the next change.
        }
    }

    func load(_ roomID: UUID) -> PlaceRecord? {
        guard let data = try? Data(contentsOf: url(for: roomID)) else { return nil }
        return decode(data)
    }

    /// Every saved Room, newest first.
    func loadAll() -> [PlaceRecord] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap(decode) }
            .sorted { $0.joinedAt > $1.joinedAt }
    }

    func delete(_ roomID: UUID) {
        try? FileManager.default.removeItem(at: url(for: roomID))
    }

    private func decode(_ data: Data) -> PlaceRecord? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(PlaceRecord.self, from: data)
    }
}
