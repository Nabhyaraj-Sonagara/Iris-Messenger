import XCTest
import CryptoKit

final class IdentityTests: XCTestCase {

    func testFingerprintVectors() {
        XCTAssertEqual(Identity.fingerprint(Data(repeating: 1, count: 32)), "72cd6e8422c407fb6d098690f1130b7d")
        XCTAssertEqual(Identity.fingerprint(Data(0..<32)), "630dcd2966c4336691125448bbb25b4f")
    }

    func testDeviceIDHashVector() {
        let defaults = UserDefaults(suiteName: "IdentityTests-\(UUID())")!
        let id = Identity.hardwareDeviceID(platformUUID: { "00000000-1111-2222-3333-444444444444" }, defaults: defaults)
        XCTAssertEqual(id, "62654394138ae0d447ebf3f6a4db7a60")
    }

    func testFallbackHasSameFormatAndIsStable() {
        let suite = "IdentityTests-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = Identity.hardwareDeviceID(platformUUID: { nil }, defaults: defaults)
        let second = Identity.hardwareDeviceID(platformUUID: { nil }, defaults: defaults)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.count, 32)
        XCTAssertTrue(first.allSatisfy { "0123456789abcdef".contains($0) })
        XCTAssertNotNil(defaults.string(forKey: Identity.deviceIDDefaultsKey))
    }

    func testFoundKeyIsLoaded() throws {
        let key = Curve25519.KeyAgreement.PrivateKey()
        let identity = try Identity.load(from: InMemoryKeyStore(key: key.rawRepresentation),
                                         deviceID: "d", displayName: "n")
        XCTAssertEqual(identity.publicKey, key.publicKey.rawRepresentation)
        XCTAssertEqual(identity.peerID, Identity.fingerprint(identity.publicKey))
        XCTAssertEqual(identity.shortID.count, 8)
    }

    func testCorruptKeyThrows() {
        XCTAssertThrowsError(try Identity.load(from: InMemoryKeyStore(key: Data([1, 2, 3])),
                                               deviceID: "d", displayName: "n")) {
            XCTAssertEqual($0 as? IdentityError, .corrupt)
        }
    }

    func testNotFoundCreatesAndSaves() throws {
        let store = InMemoryKeyStore()
        let identity = try Identity.load(from: store, deviceID: "d", displayName: "n")
        XCTAssertEqual(store.storedKey, identity.privateKey.rawRepresentation)
        let again = try Identity.load(from: store, deviceID: "d", displayName: "n")
        XCTAssertEqual(again.peerID, identity.peerID)
    }

    func testReadErrorThrows() {
        let store = InMemoryKeyStore(failLoad: KeyStoreError.keychain(-1))
        XCTAssertThrowsError(try Identity.load(from: store, deviceID: "d", displayName: "n")) {
            XCTAssertEqual($0 as? IdentityError, .unreadable)
        }
    }

    func testSaveFailureThrowsUnsaved() {
        let store = InMemoryKeyStore(failSave: KeyStoreError.keychain(-2))
        XCTAssertThrowsError(try Identity.load(from: store, deviceID: "d", displayName: "n")) {
            XCTAssertEqual($0 as? IdentityError, .unsaved)
        }
    }

    func testDeleteClearsKey() throws {
        let store = InMemoryKeyStore(key: Data(repeating: 1, count: 32))
        try store.delete()
        XCTAssertNil(store.storedKey)
    }
}
