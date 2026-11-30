import XCTest
import SwiftData

@MainActor
final class StoreTests: XCTestCase {
    var paths: AppPaths!

    override func setUp() async throws {
        paths = AppPaths(base: FileManager.default.temporaryDirectory
            .appendingPathComponent("StoreTests-\(UUID())", isDirectory: true))
        try FileManager.default.createDirectory(at: paths.base, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: paths.base)
    }

    func testNoV1StoreIsANoOp() throws {
        XCTAssertNil(try StoreSetup.moveV1StoreIfPresent(paths: paths))
    }

    func testV1StoreAndAttachmentsMovedToBackup() throws {
        let fm = FileManager.default
        for suffix in ["", "-wal", "-shm"] {
            try Data("v1".utf8).write(to: URL(fileURLWithPath: paths.v1Store.path + suffix))
        }
        try fm.createDirectory(at: paths.v1Attachments, withIntermediateDirectories: true)
        try Data("img".utf8).write(to: paths.v1Attachments.appendingPathComponent("a.png"))

        let backup = try XCTUnwrap(try StoreSetup.moveV1StoreIfPresent(paths: paths))
        XCTAssertTrue(backup.lastPathComponent.hasPrefix("v1-"))
        XCTAssertFalse(fm.fileExists(atPath: paths.v1Store.path))
        for name in ["default.store", "default.store-wal", "default.store-shm", "Attachments/a.png"] {
            XCTAssertTrue(fm.fileExists(atPath: backup.appendingPathComponent(name).path), name)
        }
        let container = try StoreSetup.openContainer(paths: paths)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Contact>()), 0)
    }

    func testStoreSurvivesReopen() throws {
        do {
            let container = try StoreSetup.openContainer(paths: paths)
            container.mainContext.insert(Contact(deviceID: "d", publicKey: Data(repeating: 1, count: 32)))
            try container.mainContext.save()
        }
        let reopened = try StoreSetup.openContainer(paths: paths)
        XCTAssertEqual(try reopened.mainContext.fetch(Queries.contact("d")).count, 1)
    }

    func testCorruptStoreThrowsAndStartFreshRecovers() throws {
        try Data(repeating: 0xAB, count: 4096).write(to: paths.v2Store)
        XCTAssertThrowsError(try StoreSetup.openContainer(paths: paths))
        let backup = try StoreSetup.backUpV2Store(paths: paths)
        XCTAssertTrue(backup.lastPathComponent.hasPrefix("v2-"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.appendingPathComponent("LanLink-v2.store").path))
        XCTAssertNoThrow(try StoreSetup.openContainer(paths: paths))
    }

    func testSchemaVersionAndTimestamp() {
        XCTAssertEqual(SchemaV2.versionIdentifier, Schema.Version(2, 0, 0))
        XCTAssertEqual(SchemaV2.models.count, 4)
        XCTAssertEqual(LanLinkMigrationPlan.stages.count, 0)
        XCTAssertEqual(AppPaths.timestamp(Date(timeIntervalSince1970: 0)).count, 15)
    }
}
