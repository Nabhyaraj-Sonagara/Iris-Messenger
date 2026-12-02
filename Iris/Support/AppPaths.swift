import Foundation

/// Every on-disk location Iris uses. Tests pass a temporary `base`, so
/// nothing touches the real `~/Library/Application Support`.
struct AppPaths: Sendable {
    let base: URL

    static var live: AppPaths {
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask).first!
        return AppPaths(base: support)
    }

    /// v2 attachments folder.
    var attachments: URL { base.appendingPathComponent("Iris/Attachments-v2", isDirectory: true) }
    /// Part files of incoming transfers.
    var incoming: URL { attachments.appendingPathComponent(".incoming", isDirectory: true) }
    var v2Store: URL { base.appendingPathComponent("Iris-v2.store") }
    /// v1's unnamed default SwiftData store.
    var v1Store: URL { base.appendingPathComponent("default.store") }
    /// v1's attachments folder.
    var v1Attachments: URL { base.appendingPathComponent("LanLink/Attachments", isDirectory: true) }
    /// Which messages were edited (`MessageEdits`).
    var edits: URL { base.appendingPathComponent("Iris/edits.json") }
    var backups: URL { base.appendingPathComponent("Iris/backups", isDirectory: true) }

    static func timestamp(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}
