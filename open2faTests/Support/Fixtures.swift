import XCTest
import CryptoSwift
@testable import open2fa

enum Sample {
    static let secretBase32 = "JBSWY3DPEHPK3PXP"
    static var secret: Data { Data(secretBase32.base32DecodedData ?? Data()) }
    static let rfcSecret = Data("12345678901234567890".utf8)

    static func totp(name: String = "alice", issuer: String = "Example") -> AccountData {
        AccountData(name: name, issuer: issuer, secret: secret)
    }

    static func hotp(counter: UInt = 1) -> AccountData {
        AccountData(type: .HOTP, name: "hotp", issuer: "Example", secret: secret, counter: counter)
    }

    static func steam() -> AccountData {
        AccountData(name: "steam", issuer: "Steam", secret: secret, steam: true)
    }
}

enum TestVault {
    static let password = "correct horse battery"

    @MainActor
    static func fastSession(storage: VaultStore) throws -> VaultSession {
        let dek = Data(repeating: 0x11, count: 32)
        let kek = Data(repeating: 0x22, count: 32)
        let header = VaultHeader(
            iterations: VaultService.iterations,
            salt: Data(repeating: 1, count: 16),
            wrappedDEK: try VaultHeader.makeWrappedDEK(dek, kek: kek),
            legacyWrapped: nil,
            dekCheck: try VaultHeader.makeCheck(dek: dek)
        )
        try storage.saveVaultHeader(header)
        return VaultSession(dek: dek, legacyKey: nil, header: header)
    }

    @MainActor
    static func realSession(vault: VaultService) async throws -> VaultSession {
        try await vault.unlock(password: password, saveKey: false, enforcePolicy: true)
    }

    @MainActor
    static func unlockedApp(env: TestDeps, accounts: [AccountData] = []) async throws -> AppModel {
        let app = AppModel(dependencies: env.dependencies)
        app.installPreviewSession(try fastSession(storage: env.storage))
        if let editor = app.editor, !accounts.isEmpty {
            try editor.commitImport(editor.previewImport(accounts))
            await editor.pendingReload?.value
        }
        return app
    }

    /// What the released app (master) left behind: salt string, 4096-round key, CryptoSwift GCM with a 16-byte IV.
    @MainActor
    static func seedV1Vault(keychain: KeychainService, storage: VaultStore, password: String, accounts: [AccountData]) throws -> Data {
        let salt = "AbCdEfGhIjKlMnOp"
        let v1Key = try PKCS5.PBKDF2(password: Array(password.utf8), salt: Array(salt.utf8),
                                      iterations: 4096, keyLength: 32, variant: .sha2(.sha256)).calculate()
        func sealV1(_ plain: Data) throws -> (iv: [UInt8], ct: Data) {
            let iv = AES.randomIV(AES.blockSize)
            let aes = try AES(key: v1Key, blockMode: GCM(iv: iv, mode: .combined), padding: .noPadding)
            return (iv, Data(try aes.encrypt([UInt8](plain))))
        }
        try keychain.setSalt(salt: salt)
        let kvcPlain = try JSONEncoder().encode(AccountData(name: "k", issuer: "k", secret: Data([1])))
        let kvc = try sealV1(kvcPlain)
        try keychain.setIV_KVC(iv: kvc.iv)
        try keychain.setKVC(kvc: kvc.ct)
        try keychain.saveParams(.legacy)

        for account in accounts {
            let sealed = try sealV1(try JSONEncoder().encode(account))
            let record = AccountRecord(id: account.id, iv: Data(sealed.iv), accountData: sealed.ct, cipherVersion: 1, isDeleted: false)
            try storage.upsert([record])
        }
        return Data(v1Key)
    }
}

/// Minimal protobuf writer for a Google Authenticator migration payload.
enum MigrationPayloadFixture {
    static func url(accounts: [Data]) -> String {
        var payload = Data()
        for account in accounts {
            payload.append(field(1, message: account))
        }
        var components = URLComponents()
        components.scheme = "otpauth-migration"
        components.host = "offline"
        components.queryItems = [URLQueryItem(name: "data", value: payload.base64EncodedString())]
        return components.string ?? ""
    }

    static func otp(secret: Data, name: String, issuer: String, algorithm: Int, digits: Int, type: Int, counter: Int = 0) -> Data {
        var body = Data()
        body.append(field(1, bytes: secret))
        body.append(field(2, bytes: Data(name.utf8)))
        body.append(field(3, bytes: Data(issuer.utf8)))
        if algorithm != 0 { body.append(field(4, varint: algorithm)) }
        if digits != 0 { body.append(field(5, varint: digits)) }
        if type != 0 { body.append(field(6, varint: type)) }
        if counter != 0 { body.append(field(7, varint: counter)) }
        return body
    }

    private static func field(_ number: Int, bytes: Data) -> Data {
        var out = varintData((number << 3) | 2)
        out.append(varintData(bytes.count))
        out.append(bytes)
        return out
    }

    private static func field(_ number: Int, message: Data) -> Data { field(number, bytes: message) }

    private static func field(_ number: Int, varint: Int) -> Data {
        var out = varintData((number << 3) | 0)
        out.append(varintData(varint))
        return out
    }

    private static func varintData(_ value: Int) -> Data {
        var v = UInt64(value)
        var out = Data()
        while true {
            let byte = UInt8(v & 0x7f)
            v >>= 7
            if v == 0 {
                out.append(byte)
                return out
            }
            out.append(byte | 0x80)
        }
    }
}
