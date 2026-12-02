import Foundation
import Observation

/// Which messages were edited, and when. Kept beside the store as a small
/// JSON file (`Iris/edits.json`) so editing needs no SwiftData migration.
/// The edited text itself is saved on the `Message`.
@MainActor
@Observable
final class MessageEdits {
    /// Edited text may be at most this long, like a Room post.
    nonisolated static let maxLength = 4000

    private(set) var editedAt: [UUID: Date] = [:]
    /// Goes up on every edit, so caches keyed on it know to refresh.
    private(set) var version = 0
    @ObservationIgnored private let file: URL?

    /// `file` nil keeps edits in memory only (tests).
    init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file),
           let stored = try? JSONDecoder().decode([UUID: Date].self, from: data) {
            editedAt = stored
        }
    }

    func isEdited(_ id: UUID) -> Bool { editedAt[id] != nil }

    /// Records an edit made at `at`. Returns false, changing nothing, when
    /// a later edit of the same message is already recorded: edits can
    /// arrive out of order.
    @discardableResult
    func record(_ id: UUID, at: Date) -> Bool {
        if let known = editedAt[id], known >= at { return false }
        editedAt[id] = at
        version += 1
        save()
        return true
    }

    func forget(_ ids: some Sequence<UUID>) {
        var changed = false
        for id in ids where editedAt.removeValue(forKey: id) != nil { changed = true }
        if changed { save() }
    }

    private func save() {
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(editedAt) {
            try? data.write(to: file, options: .atomic)
        }
    }

    /// The text an edit may set: trimmed, non-empty, at most `maxLength`.
    nonisolated static func validText(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxLength else { return nil }
        return trimmed
    }
}
