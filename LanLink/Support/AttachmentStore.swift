import Foundation

/// On-disk storage for attachments. Both sides keep a copy: the sender so
/// its bubble keeps rendering, the receiver as the delivered file.
/// Incoming files are written chunk by chunk to `<id>.part` and moved into
/// place when complete.
struct AttachmentStore: Sendable {
    let paths: AppPaths

    private var directory: URL {
        let dir = paths.attachments
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var incomingDirectory: URL {
        let dir = paths.incoming
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Strips path separators and leading dots so a peer's file name can't
    /// escape the attachments folder or hide from Finder.
    static func sanitized(_ name: String) -> String {
        var clean = name
            .components(separatedBy: CharacterSet(charactersIn: "/\\:"))
            .joined(separator: "_")
        while clean.hasPrefix(".") { clean.removeFirst() }
        return clean.isEmpty ? "file" : clean
    }

    static func finalName(id: UUID, preferredName: String) -> String {
        "\(id.uuidString.prefix(8))-\(sanitized(preferredName))"
    }

    func partURL(id: UUID) -> URL {
        incomingDirectory.appendingPathComponent("\(id.uuidString).part")
    }

    func beginIncoming(id: UUID) throws -> FileHandle {
        let url = partURL(id: id)
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return try FileHandle(forWritingTo: url)
    }

    func finishIncoming(id: UUID, name: String) throws -> URL {
        let destination = directory.appendingPathComponent(Self.finalName(id: id, preferredName: name))
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: partURL(id: id), to: destination)
        return destination
    }

    func discardIncoming(id: UUID) {
        try? FileManager.default.removeItem(at: partURL(id: id))
    }

    func removeLeftoverIncoming() {
        try? FileManager.default.removeItem(at: paths.incoming)
    }

    /// Copies a file the user is sending; returns the stored file name.
    func store(copying url: URL, preferredName: String, id: UUID) throws -> String {
        let fileName = Self.finalName(id: id, preferredName: preferredName)
        let destination = directory.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: url, to: destination)
        return fileName
    }

    func url(for fileName: String) -> URL {
        directory.appendingPathComponent(fileName)
    }

    func remove(fileName: String) {
        try? FileManager.default.removeItem(at: url(for: fileName))
    }
}
