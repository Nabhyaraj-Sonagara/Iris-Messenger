import Foundation
import Security

/// Result of reading the long-term identity key. Only `.notFound` (first
/// launch) may lead to a new key; a read error is surfaced to the user.
enum KeyLoadResult {
    case found(Data)
    case notFound
    case error(Error)
}

enum KeyStoreError: Error, Equatable {
    case keychain(OSStatus)
}

/// Where the Curve25519 identity key lives. Callers only see this protocol,
/// so tests inject `InMemoryKeyStore` and Phase 1 can swap in a file store.
protocol KeyStore: Sendable {
    func load() -> KeyLoadResult
    func save(_ key: Data) throws
    func delete() throws
}

/// The Keychain store. The query is exactly v1's, so the v1 key is reused
/// when the new build's signature can still read it (Open Question Q1).
struct KeychainKeyStore: KeyStore {
    static let service = "com.lanlink.identity"
    static let account = "curve25519.private-key"

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Self.service,
         kSecAttrAccount as String: Self.account]
    }

    func load() -> KeyLoadResult {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else {
                return .error(KeyStoreError.keychain(errSecDecode))
            }
            return .found(data)
        case errSecItemNotFound:
            return .notFound
        default:
            return .error(KeyStoreError.keychain(status))
        }
    }

    func save(_ key: Data) throws {
        var add = baseQuery
        add[kSecValueData as String] = key
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update: [String: Any] = [kSecValueData as String: key]
            let updateStatus = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
            guard updateStatus == errSecSuccess else { throw KeyStoreError.keychain(updateStatus) }
            return
        }
        guard status == errSecSuccess else { throw KeyStoreError.keychain(status) }
    }

    func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeyStoreError.keychain(status)
        }
    }
}

/// Test store. `failLoad` / `failSave` exercise the error paths.
final class InMemoryKeyStore: KeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var key: Data?
    private let failLoad: Error?
    private let failSave: Error?

    init(key: Data? = nil, failLoad: Error? = nil, failSave: Error? = nil) {
        self.key = key
        self.failLoad = failLoad
        self.failSave = failSave
    }

    var storedKey: Data? {
        lock.lock(); defer { lock.unlock() }
        return key
    }

    func load() -> KeyLoadResult {
        lock.lock(); defer { lock.unlock() }
        if let failLoad { return .error(failLoad) }
        if let key { return .found(key) }
        return .notFound
    }

    func save(_ key: Data) throws {
        lock.lock(); defer { lock.unlock() }
        if let failSave { throw failSave }
        self.key = key
    }

    func delete() throws {
        lock.lock(); defer { lock.unlock() }
        key = nil
    }
}
