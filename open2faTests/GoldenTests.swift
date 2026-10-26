import XCTest
import CryptoKit
import CryptoSwift
@testable import open2fa

/// Frozen `.o2fa` and v1-vault bytes. Regenerate with OPEN2FA_REGEN_FIXTURES=1.
@MainActor
final class GoldenTests: XCTestCase {
    private let password = "correct horse battery"
    private let created = Date(timeIntervalSince1970: 1_700_000_000)

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
    }

    private var totp: AccountData {
        AccountData(id: "golden-totp", name: "golden", issuer: "Open2FA",
                    secret: Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]), created: created)
    }

    private var hotp: AccountData {
        AccountData(id: "golden-hotp", type: .HOTP, name: "counter", issuer: "Open2FA",
                    secret: Data([9, 9, 9, 9, 9, 9, 9, 9, 9, 9]), counter: 7, created: created)
    }

    func testV8Fixture() async throws {
        let data = try frozen("backup_v8.o2fa", try await makeV8())
        let opened = try await BackupReader.accounts(from: data, password: password)
        XCTAssertEqual(opened.map(\.id), ["golden-totp"])
        XCTAssertEqual(opened.first?.secret, totp.secret)
        do {
            _ = try await BackupReader.accounts(from: data, password: "wrong password!!")
            XCTFail("wrong password must fail")
        } catch BackupReadError.wrongPassword {}
    }

    func testV7Fixture() async throws {
        let data = try frozen("backup_v7.o2fa", try await makeV7())
        let opened = try await BackupReader.accounts(from: data, password: password)
        XCTAssertEqual(opened.map(\.name), ["golden"])
        XCTAssertEqual(opened.first?.secret, totp.secret)
        do {
            _ = try await BackupReader.accounts(from: data, password: "wrong password!!")
            XCTFail("wrong password must fail")
        } catch BackupReadError.wrongPassword {}
    }

    func testLegacyFixture() async throws {
        let data = try frozen("legacy_codes.o2fa", try makeLegacy())
        let opened = try await BackupReader.accounts(from: data, password: password)
        XCTAssertEqual(Set(opened.map(\.name)), ["golden", "counter"])
        XCTAssertEqual(opened.first { $0.name == "counter" }?.type, .HOTP)
        do {
            _ = try await BackupReader.accounts(from: data, password: "wrong password!!")
            XCTFail("wrong password must fail")
        } catch BackupReadError.wrongPassword {}
    }

    func testV1VaultFixture() async throws {
        let data = try frozen("v1_vault.json", try makeV1JSON())
        let fixture = try JSONDecoder().decode(V1VaultFixture.self, from: data)

        let storage = StorageService(inMemory: true)
        let keychain = KeychainService(inMemory: true)
        keychain.reset()
        VaultService.storage = storage
        VaultService.keychain = keychain
        UserDefaultsService.set(false, forKey: .alreadyInited)
        UserDefaultsService.set(false, forKey: .cloudSync)

        keychain.setSalt(salt: fixture.salt)
        keychain.setIV_KVC(iv: [UInt8](Data(base64Encoded: fixture.kvcIV) ?? Data()))
        keychain.setKVC(kvc: Data(base64Encoded: fixture.kvc) ?? Data())
        keychain.saveParams(.legacy)
        let object = AccountObject()
        object.id = fixture.accountID
        object.iv = Data(base64Encoded: fixture.accountIV) ?? Data()
        object.account_data = Data(base64Encoded: fixture.accountData) ?? Data()
        object.cipherVersion = 1
        try storage.realm?.write { storage.realm?.add(object) }

        do {
            _ = try await VaultService.unlock(password: "wrong password!!", saveKey: false, enforcePolicy: false)
            XCTFail("wrong password must fail")
        } catch VaultUnlockError.wrongPassword {}

        let session = try await VaultService.unlock(password: password, saveKey: false, enforcePolicy: false)
        let cm = CryptoService(key: session.dek, legacyKey: session.legacyKey)
        let read = storage.fetch(by: AccountObject.self).compactMap { AccountData($0, cm: cm) }
        XCTAssertEqual(read.map(\.name), ["golden"])
        XCTAssertEqual(read.first?.secret, totp.secret)
    }

    // MARK: Frozen bytes

    /// Committed bytes in `Fixtures/` are the oracle. `made` is only the fallback before those files exist.
    private func frozen(_ name: String, _ made: Data) throws -> Data {
        let url = fixtures.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) {
            return try Data(contentsOf: url)
        }
        print("FIXTURE \(name) \(made.base64EncodedString())")
        return made
    }

    private func makeV8() async throws -> Data {
        let salt = Data(repeating: 0x0A, count: 16)
        let key = try await CryptoService.deriveKey(password: password, salt: salt, iterations: VaultService.iterations)
        let plain = try JSONEncoder().encode([totp])
        let nonce = try AES.GCM.Nonce(data: Data(repeating: 0x0B, count: 12))
        let box = try AES.GCM.seal(plain, using: SymmetricKey(data: key), nonce: nonce, authenticating: VaultService.backupAAD)
        let file = AccountsFileStruct(exportKDF: ExportKDF(iterations: VaultService.iterations, salt: salt.base64EncodedString()),
                                      iv: [UInt8](Data(nonce)), accounts: box.ciphertext + box.tag)
        return try JSONEncoder().encode(file)
    }

    private func makeV7() async throws -> Data {
        let salt = "0123456789abcdef"
        let key = try PKCS5.PBKDF2(password: Array(password.utf8), salt: Array(salt.utf8),
                                   iterations: 4096, keyLength: 32, variant: .sha2(.sha256)).calculate()
        let accountIV = [UInt8](repeating: 0x21, count: 16)
        let kvcIV = [UInt8](repeating: 0x22, count: 16)
        let accounts = try sealLegacyGCM(try JSONEncoder().encode([totp]), key: key, iv: accountIV)
        let kvcPlain = try JSONEncoder().encode(AccountData(id: "kvc", name: "k", issuer: "k", secret: Data([1]), created: created))
        let kvc = try sealLegacyGCM(kvcPlain, key: key, iv: kvcIV)
        let header = PublicEncryptData(salt: salt, iv_kvc: kvcIV, kvc: kvc, params: .legacy)
        let file = V7File(core_version: "7.0.0", publicEncryptData: header, iv: accountIV, accounts: accounts)
        return try JSONEncoder().encode(file)
    }

    private func makeLegacy() throws -> Data {
        let rows = [
            CoreOpen2FA_AccountData(id: UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!, type: .TOTP,
                                    date: created, name: "golden", issuer: "Open2FA", secret: "AEBAGBAFAYDQQCIK"),
            CoreOpen2FA_AccountData(id: UUID(uuidString: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")!, type: .HOTP,
                                    date: created, name: "counter", issuer: "Open2FA", secret: "JBSWY3DPEHPK3PXP", counter: 7)
        ]
        let json = try JSONEncoder().encode(rows)
        let aes = try AES(key: password.md5(), iv: "0123456789abcdef")
        let cipher = Data(try aes.encrypt([UInt8](json)))
        let file = LegacyFile(core_version: "1.0.0", IV: "0123456789abcdef", codes: cipher)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(file)
    }

    private func makeV1JSON() throws -> Data {
        let salt = "AbCdEfGhIjKlMnOp"
        let key = try PKCS5.PBKDF2(password: Array(password.utf8), salt: Array(salt.utf8),
                                   iterations: 4096, keyLength: 32, variant: .sha2(.sha256)).calculate()
        let accountIV = [UInt8](repeating: 0x31, count: 16)
        let kvcIV = [UInt8](repeating: 0x32, count: 16)
        let account = try sealLegacyGCM(try JSONEncoder().encode(totp), key: key, iv: accountIV)
        let kvcPlain = try JSONEncoder().encode(AccountData(id: "kvc", name: "k", issuer: "k", secret: Data([1]), created: created))
        let kvc = try sealLegacyGCM(kvcPlain, key: key, iv: kvcIV)
        let fixture = V1VaultFixture(salt: salt, kvcIV: Data(kvcIV).base64EncodedString(), kvc: kvc.base64EncodedString(),
                                     accountID: totp.id, accountIV: Data(accountIV).base64EncodedString(),
                                     accountData: account.base64EncodedString())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(fixture)
    }

    private func sealLegacyGCM(_ plain: Data, key: [UInt8], iv: [UInt8]) throws -> Data {
        let aes = try AES(key: key, blockMode: GCM(iv: iv, mode: .combined), padding: .noPadding)
        return Data(try aes.encrypt([UInt8](plain)))
    }
}

private struct V7File: Encodable {
    let core_version: String
    let publicEncryptData: PublicEncryptData
    let iv: [UInt8]
    let accounts: Data
}

private struct LegacyFile: Encodable {
    let core_version: String
    let IV: String
    let codes: Data
}

private struct V1VaultFixture: Codable {
    let salt: String
    let kvcIV: String
    let kvc: String
    let accountID: String
    let accountIV: String
    let accountData: String
}
