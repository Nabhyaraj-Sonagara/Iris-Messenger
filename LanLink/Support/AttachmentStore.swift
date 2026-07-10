import Foundation

/// On-disk storage for message attachments, inside the app's sandbox
/// container (Application Support/LanLink/Attachments). Both sides of a
/// transfer keep a copy here: the sender so its bubble keeps rendering
/// after the source file moves, the receiver as the delivered artifact.
enum AttachmentStore {

    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first!
        let dir = base.appendingPathComponent("LanLink/Attachments", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Strips path separators and leading dots so a malicious peer's file
    /// name ("../../evil", ".hidden") can't escape the attachments
    /// directory or vanish from Finder.
    static func sanitized(_ name: String) -> String {
        var clean = name
            .components(separatedBy: CharacterSet(charactersIn: "/\\:"))
            .joined(separator: "_")
        while clean.hasPrefix(".") { clean.removeFirst() }
        return clean.isEmpty ? "file" : clean
    }

    /// Writes attachment bytes under a collision-proof name and returns
    /// that file name (relative, for persistence on the Message row).
    static func store(_ data: Data, preferredName: String, id: UUID) throws -> String {
        let fileName = "\(id.uuidString.prefix(8))-\(sanitized(preferredName))"
        try data.write(to: directory.appendingPathComponent(fileName), options: .atomic)
        return fileName
    }

    static func url(for fileName: String) -> URL {
        directory.appendingPathComponent(fileName)
    }
}
