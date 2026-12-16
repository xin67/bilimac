import CryptoKit
import Foundation
import IOKit
import Security

public protocol CredentialStoreProtocol: Sendable {
    func load(for role: AccountRole) async throws -> BiliCredentials?
    func save(_ credentials: BiliCredentials, for role: AccountRole) async throws
    func delete(for role: AccountRole) async throws
    func allRoles() async throws -> [AccountRole]

    func loadAccountPool() async throws -> [Int64: BiliCredentials]
    func saveAccountToPool(_ credentials: BiliCredentials) async throws
    func deleteAccountFromPool(mid: Int64) async throws
}

public extension CredentialStoreProtocol {
    func loadAccountPool() async throws -> [Int64: BiliCredentials] { [:] }
    func saveAccountToPool(_ credentials: BiliCredentials) async throws {}
    func deleteAccountFromPool(mid: Int64) async throws {}
}

public actor InMemoryCredentialStore: CredentialStoreProtocol {
    private var storage: [AccountRole: BiliCredentials]
    private var poolStorage: [Int64: BiliCredentials] = [:]

    public init(initial: [AccountRole: BiliCredentials] = [:]) {
        self.storage = initial
        for (role, creds) in initial where role != .anonymous && creds.isLoggedIn {
            poolStorage[creds.mid] = creds
        }
    }

    public func load(for role: AccountRole) async throws -> BiliCredentials? {
        storage[role]
    }

    public func save(_ credentials: BiliCredentials, for role: AccountRole) async throws {
        storage[role] = credentials
    }

    public func delete(for role: AccountRole) async throws {
        storage.removeValue(forKey: role)
    }

    public func allRoles() async throws -> [AccountRole] {
        AccountRole.allCases.filter { storage[$0] != nil }
    }

    public func loadAccountPool() async throws -> [Int64: BiliCredentials] {
        poolStorage
    }

    public func saveAccountToPool(_ credentials: BiliCredentials) async throws {
        guard credentials.isLoggedIn else { return }
        poolStorage[credentials.mid] = credentials
    }

    public func deleteAccountFromPool(mid: Int64) async throws {
        poolStorage.removeValue(forKey: mid)
    }
}

/// Machine-bound AES-256-GCM encrypted file store in Application Support.
/// Avoids macOS Login Keychain per-launch authorization dialogs on ad-hoc signed builds
/// while never persisting plaintext credentials.
public actor EncryptedFileCredentialStore: CredentialStoreProtocol {
    public static let defaultService = "com.bilimac.credentials"
    private static let poolKeyPrefix = "pool_"

    private let service: String
    private let fileURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var cache: [String: BiliCredentials]?

    public init(
        service: String = EncryptedFileCredentialStore.defaultService,
        directoryURL: URL? = nil
    ) {
        self.service = service
        let baseDir = directoryURL ?? EncryptedFileCredentialStore.defaultDirectoryURL()
        self.fileURL = baseDir.appendingPathComponent("credentials.enc", isDirectory: false)
    }

    public func load(for role: AccountRole) async throws -> BiliCredentials? {
        let store = try loadStoreIfNeeded()
        return store[role.rawValue]
    }

    public func save(_ credentials: BiliCredentials, for role: AccountRole) async throws {
        var store = (try? loadStoreIfNeeded()) ?? [:]
        store[role.rawValue] = credentials
        try persistStore(store)
        cache = store
    }

    public func delete(for role: AccountRole) async throws {
        var store = (try? loadStoreIfNeeded()) ?? [:]
        store.removeValue(forKey: role.rawValue)
        try persistStore(store)
        cache = store
    }

    public func allRoles() async throws -> [AccountRole] {
        let store = try loadStoreIfNeeded()
        return AccountRole.allCases.filter { store[$0.rawValue] != nil }
    }

    public func loadAccountPool() async throws -> [Int64: BiliCredentials] {
        let store = try loadStoreIfNeeded()
        var pool: [Int64: BiliCredentials] = [:]
        for (key, creds) in store where key.hasPrefix(Self.poolKeyPrefix) && creds.isLoggedIn {
            pool[creds.mid] = creds
        }
        return pool
    }

    public func saveAccountToPool(_ credentials: BiliCredentials) async throws {
        guard credentials.isLoggedIn else { return }
        var store = (try? loadStoreIfNeeded()) ?? [:]
        store["\(Self.poolKeyPrefix)\(credentials.mid)"] = credentials
        try persistStore(store)
        cache = store
    }

    public func deleteAccountFromPool(mid: Int64) async throws {
        var store = (try? loadStoreIfNeeded()) ?? [:]
        store.removeValue(forKey: "\(Self.poolKeyPrefix)\(mid)")
        try persistStore(store)
        cache = store
    }

    private func loadStoreIfNeeded() throws -> [String: BiliCredentials] {
        if let cache {
            return cache
        }
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            cache = [:]
            return [:]
        }
        let ciphertext = try Data(contentsOf: fileURL)
        guard !ciphertext.isEmpty else {
            cache = [:]
            return [:]
        }
        do {
            let key = deriveSymmetricKey()
            let sealedBox = try AES.GCM.SealedBox(combined: ciphertext)
            let plaintext = try AES.GCM.open(sealedBox, using: key)
            let decoded = try decoder.decode([String: BiliCredentials].self, from: plaintext)
            cache = decoded
            return decoded
        } catch {
            // Corrupted or hardware-mismatched file: reset cleanly instead of blocking launch
            cache = [:]
            return [:]
        }
    }

    private func persistStore(_ store: [String: BiliCredentials]) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let plaintext: Data
        do {
            plaintext = try encoder.encode(store)
        } catch {
            throw BiliAPIError.decodingFailed(error.localizedDescription)
        }

        let key = deriveSymmetricKey()
        let sealedBox = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealedBox.combined else {
            throw BiliAPIError.decodingFailed("Failed to serialize encrypted credentials")
        }

        try combined.write(to: fileURL, options: [.atomic])
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: fileURL.path
        )
    }

    private func deriveSymmetricKey() -> SymmetricKey {
        let machineUUID = EncryptedFileCredentialStore.hardwareUUID() ?? "bilimac-local-fallback-uuid"
        let material = "\(machineUUID)::\(service)::BiliMac.AES256GCM.v1"
        let digest = SHA256.hash(data: Data(material.utf8))
        return SymmetricKey(data: digest)
    }

    private static func defaultDirectoryURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("BiliMac", isDirectory: true)
    }

    private static func hardwareUUID() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let cfUUID = IORegistryEntryCreateCFProperty(
            service,
            kIOPlatformUUIDKey as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }
        return cfUUID as? String
    }
}

public actor KeychainCredentialStore: CredentialStoreProtocol {
    public static let defaultService = "com.bilimac.credentials"

    private let service: String
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(service: String = KeychainCredentialStore.defaultService) {
        self.service = service
    }

    public func load(for role: AccountRole) async throws -> BiliCredentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: role.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)

        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw BiliAPIError.keychainError(status)
        }
        guard let data = item as? Data else {
            throw BiliAPIError.decodingFailed("Keychain item is not Data for role \(role.rawValue)")
        }

        do {
            return try decoder.decode(BiliCredentials.self, from: data)
        } catch {
            throw BiliAPIError.decodingFailed(error.localizedDescription)
        }
    }

    public func save(_ credentials: BiliCredentials, for role: AccountRole) async throws {
        let data: Data
        do {
            data = try encoder.encode(credentials)
        } catch {
            throw BiliAPIError.decodingFailed(error.localizedDescription)
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: role.rawValue,
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw BiliAPIError.keychainError(addStatus)
            }
            return
        }

        throw BiliAPIError.keychainError(updateStatus)
    }

    public func delete(for role: AccountRole) async throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: role.rawValue,
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BiliAPIError.keychainError(status)
        }
    }

    public func allRoles() async throws -> [AccountRole] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecItemNotFound {
            return []
        }
        guard status == errSecSuccess else {
            throw BiliAPIError.keychainError(status)
        }
        guard let items = result as? [[String: Any]] else {
            return []
        }

        let storedAccounts = Set(items.compactMap { $0[kSecAttrAccount as String] as? String })
        return AccountRole.allCases.filter { storedAccounts.contains($0.rawValue) }
    }
}
