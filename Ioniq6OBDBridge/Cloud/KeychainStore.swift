import Foundation
import Security

/// Abstraction over Keychain storage so `BlueLinkClient` is 100% unit-testable without entitlements.
public protocol KeychainStoring: Sendable {
    func saveData(_ data: Data, forKey key: String) throws
    func loadData(forKey key: String) throws -> Data?
    func deleteValue(forKey key: String) throws
}

public extension KeychainStoring {
    func saveString(_ value: String, forKey key: String) throws {
        try saveData(Data(value.utf8), forKey: key)
    }

    func loadString(forKey key: String) throws -> String? {
        guard let data = try loadData(forKey: key) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func saveCodable<T: Encodable>(_ value: T, forKey key: String) throws {
        let data = try JSONEncoder().encode(value)
        try saveData(data, forKey: key)
    }

    func loadCodable<T: Decodable>(_ type: T.Type, forKey key: String) throws -> T? {
        guard let data = try loadData(forKey: key) else { return nil }
        return try JSONDecoder().decode(type, from: data)
    }
}

public enum KeychainStoreError: Error, LocalizedError, Equatable, Sendable {
    case unexpectedStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            return "Keychain operation failed with status \(status)."
        }
    }
}

/// Secure Keychain wrapper for Hyundai BlueLink US credentials and OAuth tokens.
/// Uses `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` so background widget intents and
/// Shortcuts can refresh/send commands while the phone is locked after first unlock.
public final class KeychainStore: KeychainStoring, @unchecked Sendable {
    public static let shared = KeychainStore()

    private let service: String
    private let accessGroup: String?

    public init(service: String = "dev.ioniq6.obdbridge.bluelink", accessGroup: String? = nil) {
        self.service = service
        self.accessGroup = accessGroup
    }

    public func saveData(_ data: Data, forKey key: String) throws {
        var query = baseQuery(forKey: key)
        let statusCheck = SecItemCopyMatching(query as CFDictionary, nil)

        if statusCheck == errSecSuccess {
            let attributesToUpdate: [String: Any] = [
                kSecValueData as String: data
            ]
            let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
            guard updateStatus == errSecSuccess else {
                throw KeychainStoreError.unexpectedStatus(updateStatus)
            }
        } else {
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(query as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainStoreError.unexpectedStatus(addStatus)
            }
        }
    }

    public func loadData(forKey key: String) throws -> Data? {
        var query = baseQuery(forKey: key)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
        return result as? Data
    }

    public func deleteValue(forKey key: String) throws {
        let query = baseQuery(forKey: key)
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
    }

    private func baseQuery(forKey key: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        if let accessGroup, !accessGroup.isEmpty {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        return query
    }
}

/// Thread-safe in-memory Keychain implementation for deterministic unit tests and previews.
public final class InMemoryKeychainStore: KeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]

    public init() {}

    public func saveData(_ data: Data, forKey key: String) throws {
        lock.lock()
        storage[key] = data
        lock.unlock()
    }

    public func loadData(forKey key: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return storage[key]
    }

    public func deleteValue(forKey key: String) throws {
        lock.lock()
        storage.removeValue(forKey: key)
        lock.unlock()
    }
}
