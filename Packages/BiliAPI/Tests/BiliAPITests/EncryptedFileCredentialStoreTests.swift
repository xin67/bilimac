import Foundation
import Testing
@testable import BiliAPI

@Suite("EncryptedFileCredentialStore Tests")
struct EncryptedFileCredentialStoreTests {
    @Test("Saves, encrypts on disk, reloads across instances, and deletes credentials")
    func roundTripEncryptedStorage() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bilimac-cred-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store1 = EncryptedFileCredentialStore(service: "com.bilimac.test", directoryURL: tempDir)
        let creds = BiliCredentials(
            mid: 123456,
            accessKey: "secret_access_token_xyz",
            refreshToken: "secret_refresh_token_abc",
            cookies: ["SESSDATA": "very_secret_sessdata_value", "bili_jct": "csrf123"]
        )

        try await store1.save(creds, for: .main)

        // Verify on-disk file is encrypted (no plaintext secrets)
        let fileURL = tempDir.appendingPathComponent("credentials.enc")
        let rawData = try Data(contentsOf: fileURL)
        let rawText = String(decoding: rawData, as: UTF8.self)
        #expect(!rawText.contains("very_secret_sessdata_value"))
        #expect(!rawText.contains("secret_access_token_xyz"))

        // Reload from a brand-new store instance (simulates app relaunch)
        let store2 = EncryptedFileCredentialStore(service: "com.bilimac.test", directoryURL: tempDir)
        let loaded = try await store2.load(for: .main)
        #expect(loaded == creds)
        #expect(try await store2.allRoles() == [.main])

        // Delete and verify cleared
        try await store2.delete(for: .main)
        #expect(try await store2.load(for: .main) == nil)
        #expect(try await store2.allRoles().isEmpty)
    }
}
