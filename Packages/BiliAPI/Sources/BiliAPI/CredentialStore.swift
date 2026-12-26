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
        var store = try loadStoreIfNeeded()
        store[role.rawValue] = credentials
        try persistStore(store)
        cache = store
    }

    public func delete(for role: AccountRole) async throws {
        var store = try loadStoreIfNeeded()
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
        var store = try loadStoreIfNeeded()
        store["\(Self.poolKeyPrefix)\(credentials.mid)"] = credentials
        try persistStore(store)
        cache = store
    }

    public func deleteAccountFromPool(mid: Int64) async throws {
        var store = try loadStoreIfNeeded()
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
        // 1. 优先用本地 0600 随机主密钥文件解密（免 Keychain 授权弹窗）
        if let masterKey = try? loadOrCreateMasterKey(createIfMissing: false) {
            if let decoded = try? decryptStore(ciphertext, using: masterKey) {
                cache = decoded
                return decoded
            }
        }
        // 2. 兼容老版本 v1 加密文件：一次性解密并无缝迁移到本地 0600 随机主密钥
        if let legacyKey = deriveLegacySymmetricKey(),
           let legacyDecoded = try? decryptStore(ciphertext, using: legacyKey) {
            cache = legacyDecoded
            if let masterKey = try? loadOrCreateMasterKey(createIfMissing: true) {
                try? persistStore(legacyDecoded, using: masterKey)
            }
            return legacyDecoded
        }
        // 3. 文件损坏或无法解密：备份损坏文件并抛出错误，严禁静默清空并覆盖整库
        backupCorruptedFile()
        throw BiliAPIError.decodingFailed("Credentials store is corrupted; backed up original file instead of overwriting.")
    }

    private func decryptStore(_ ciphertext: Data, using key: SymmetricKey) throws -> [String: BiliCredentials] {
        let sealedBox = try AES.GCM.SealedBox(combined: ciphertext)
        let plaintext = try AES.GCM.open(sealedBox, using: key)
        return try decoder.decode([String: BiliCredentials].self, from: plaintext)
    }

    private func backupCorruptedFile() {
        let ts = Int(Date().timeIntervalSince1970)
        let backupURL = fileURL.deletingLastPathComponent()
            .appendingPathComponent("credentials.enc.corrupted.\(ts)", isDirectory: false)
        try? FileManager.default.moveItem(at: fileURL, to: backupURL)
    }

    private func persistStore(_ store: [String: BiliCredentials], using explicitKey: SymmetricKey? = nil) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let plaintext: Data
        do {
            plaintext = try encoder.encode(store)
        } catch {
            throw BiliAPIError.decodingFailed(error.localizedDescription)
        }

        let key: SymmetricKey
        if let explicitKey {
            key = explicitKey
        } else {
            key = try loadOrCreateMasterKey(createIfMissing: true)
        }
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

    /// 随机 256-bit 主密钥存于同目录 0600 权限本地密钥文件，彻底避免 ad-hoc 签名触发 macOS Keychain 弹窗。
    private func loadOrCreateMasterKey(createIfMissing: Bool) throws -> SymmetricKey {
        let dir = fileURL.deletingLastPathComponent()
        return try Self.loadOrCreateLocalMasterKey(in: dir, createIfMissing: createIfMissing)
    }

    private static func loadOrCreateLocalMasterKey(in directory: URL, createIfMissing: Bool) throws -> SymmetricKey {
        let keyURL = directory.appendingPathComponent(".master.key", isDirectory: false)
        if let existing = try? Data(contentsOf: keyURL), existing.count == 32 {
            return SymmetricKey(data: existing)
        }
        guard createIfMissing else {
            throw BiliAPIError.decodingFailed("Local master key not found")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let newKey = SymmetricKey(size: .bits256)
        let keyData = newKey.withUnsafeBytes { Data($0) }
        try keyData.write(to: keyURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
        return newKey
    }

    /// 使用本地 0600 随机主密钥加密存储独立敏感配置（如 WebDAV 密码），不调用系统 Keychain。
    public static func saveLocalSecret(_ value: String, named fileName: String) {
        let dir = defaultDirectoryURL()
        let targetURL = dir.appendingPathComponent(fileName, isDirectory: false)
        if value.isEmpty {
            try? FileManager.default.removeItem(at: targetURL)
            return
        }
        guard let key = try? loadOrCreateLocalMasterKey(in: dir, createIfMissing: true),
              let sealed = try? AES.GCM.seal(Data(value.utf8), using: key),
              let combined = sealed.combined else {
            return
        }
        try? combined.write(to: targetURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: targetURL.path)
    }

    /// 读取本地加密存储的独立敏感配置。
    public static func loadLocalSecret(named fileName: String) -> String? {
        let dir = defaultDirectoryURL()
        let targetURL = dir.appendingPathComponent(fileName, isDirectory: false)
        guard let key = try? loadOrCreateLocalMasterKey(in: dir, createIfMissing: false),
              let combined = try? Data(contentsOf: targetURL),
              !combined.isEmpty,
              let box = try? AES.GCM.SealedBox(combined: combined),
              let plaintext = try? AES.GCM.open(box, using: key) else {
            return nil
        }
        return String(data: plaintext, encoding: .utf8)
    }

    /// 仅用于读取历史 v1 加密文件并执行一次性迁移，不再用于新凭证加密。
    private func deriveLegacySymmetricKey() -> SymmetricKey? {
        guard let machineUUID = EncryptedFileCredentialStore.hardwareUUID(), !machineUUID.isEmpty else {
            return nil
        }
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

    private static let poolKeyPrefix = "pool_"

    public func loadAccountPool() async throws -> [Int64: BiliCredentials] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return [:]
        }
        guard status == errSecSuccess else {
            throw BiliAPIError.keychainError(status)
        }
        guard let items = result as? [[String: Any]] else {
            return [:]
        }
        var pool: [Int64: BiliCredentials] = [:]
        for item in items {
            guard let account = item[kSecAttrAccount as String] as? String,
                  account.hasPrefix(Self.poolKeyPrefix),
                  let data = item[kSecValueData as String] as? Data,
                  let creds = try? decoder.decode(BiliCredentials.self, from: data),
                  creds.isLoggedIn else {
                continue
            }
            pool[creds.mid] = creds
        }
        return pool
    }

    public func saveAccountToPool(_ credentials: BiliCredentials) async throws {
        guard credentials.isLoggedIn else { return }
        let data: Data
        do {
            data = try encoder.encode(credentials)
        } catch {
            throw BiliAPIError.decodingFailed(error.localizedDescription)
        }
        let accountKey = "\(Self.poolKeyPrefix)\(credentials.mid)"
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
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

    public func deleteAccountFromPool(mid: Int64) async throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "\(Self.poolKeyPrefix)\(mid)",
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BiliAPIError.keychainError(status)
        }
    }
}
