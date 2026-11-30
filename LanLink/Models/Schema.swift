import Foundation
import SwiftData

enum SchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [Contact.self, Message.self, Conversation.self, OutboxItem.self]
    }
}

enum LanLinkMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV2.self] }
    static var stages: [MigrationStage] { [] }
}

enum StoreSetup {
    /// Moves v1's `default.store` (+ `-wal`/`-shm`) and its Attachments
    /// folder to `backups/v1-<timestamp>/`. Returns the backup folder, or
    /// `nil` if there was no v1 store.
    @discardableResult
    static func moveV1StoreIfPresent(paths: AppPaths, now: Date = Date()) throws -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.v1Store.path) else { return nil }
        let backup = paths.backups.appendingPathComponent("v1-\(AppPaths.timestamp(now))", isDirectory: true)
        try fm.createDirectory(at: backup, withIntermediateDirectories: true)
        for suffix in ["", "-wal", "-shm"] {
            let source = URL(fileURLWithPath: paths.v1Store.path + suffix)
            if fm.fileExists(atPath: source.path) {
                try fm.moveItem(at: source, to: backup.appendingPathComponent(source.lastPathComponent))
            }
        }
        if fm.fileExists(atPath: paths.v1Attachments.path) {
            try fm.moveItem(at: paths.v1Attachments, to: backup.appendingPathComponent("Attachments"))
        }
        return backup
    }

    static func openContainer(paths: AppPaths) throws -> ModelContainer {
        try FileManager.default.createDirectory(at: paths.base, withIntermediateDirectories: true)
        let schema = Schema(versionedSchema: SchemaV2.self)
        let configuration = ModelConfiguration(schema: schema, url: paths.v2Store)
        return try ModelContainer(for: schema, migrationPlan: LanLinkMigrationPlan.self,
                                  configurations: [configuration])
    }

    static func inMemoryContainer() throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV2.self)
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// "Start fresh": moves the v2 store files to `backups/v2-<timestamp>/`.
    @discardableResult
    static func backUpV2Store(paths: AppPaths, now: Date = Date()) throws -> URL {
        let fm = FileManager.default
        let backup = paths.backups.appendingPathComponent("v2-\(AppPaths.timestamp(now))", isDirectory: true)
        try fm.createDirectory(at: backup, withIntermediateDirectories: true)
        for suffix in ["", "-wal", "-shm"] {
            let source = URL(fileURLWithPath: paths.v2Store.path + suffix)
            if fm.fileExists(atPath: source.path) {
                try fm.moveItem(at: source, to: backup.appendingPathComponent(source.lastPathComponent))
            }
        }
        return backup
    }
}
