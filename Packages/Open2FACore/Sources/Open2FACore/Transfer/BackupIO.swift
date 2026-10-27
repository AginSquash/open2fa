import Foundation
import CryptoSwift

public enum BackupReadError: Error, Equatable, Sendable {
    case wrongFormat
    case wrongPassword
}

public enum BackupReader {
    public static func accounts(from data: Data, password: String) async throws -> [AccountData] {
        if let file = try? JSONDecoder().decode(AccountsFileStruct.self, from: data) {
            return try await decryptCurrent(file, password: password)
        }
        if let legacy = try? JSONDecoder().decode(CodesFile_legacy.self, from: data) {
            guard let rows = decryptLegacy(legacy, password: password) else { throw BackupReadError.wrongPassword }
            return rows.compactMap(AccountData.init)
        }
        throw BackupReadError.wrongFormat
    }

    private static func decryptCurrent(_ file: AccountsFileStruct, password: String) async throws -> [AccountData] {
        if let kdf = file.exportKDF {
            guard kdf.iterations == BackupWriter.iterations,
                  let salt = Data(base64Encoded: kdf.salt),
                  let accountsEncrypted = file.accounts,
                  let key = try? await FileCrypto.deriveKey(password: password, salt: salt, iterations: kdf.iterations) else {
                throw BackupReadError.wrongPassword
            }
            guard let decrypted = FileCrypto.open(iv: Data(file.iv), payload: accountsEncrypted, key: key,
                                                  cipherVersion: KDFParams.current.cipherVersion, aad: BackupWriter.backupAAD),
                  let accounts = try? JSONDecoder().decode([AccountData].self, from: decrypted) else {
                throw BackupReadError.wrongPassword
            }
            return accounts
        }

        guard let publicData = file.publicEncryptData else { throw BackupReadError.wrongFormat }
        let params = publicData.kdfParams
        guard KDFParams.isAllowed(params),
              let salt = FileCrypto.saltData(stored: publicData.salt, isBase64: params.saltIsBase64),
              let key = try? await FileCrypto.deriveKey(password: password, salt: salt, iterations: params.iterations) else {
            throw BackupReadError.wrongPassword
        }
        if let accountsEncrypted = file.accounts {
            let cipher = file.accountsCipherVersion ?? params.cipherVersion
            guard let decrypted = FileCrypto.open(iv: Data(file.iv), payload: accountsEncrypted, key: key, cipherVersion: cipher, aad: nil),
                  let accounts = try? JSONDecoder().decode([AccountData].self, from: decrypted) else {
                throw BackupReadError.wrongPassword
            }
            return accounts
        }
        guard FileCrypto.open(iv: Data(publicData.iv_kvc), payload: publicData.kvc, key: key, cipherVersion: 1, aad: nil)
            .flatMap({ try? JSONDecoder().decode(AccountData.self, from: $0) }) != nil else {
            throw BackupReadError.wrongPassword
        }
        return []
    }

    private static func decryptLegacy(_ file: CodesFile_legacy, password: String) -> [CoreOpen2FA_AccountData]? {
        guard let codes = file.codes else { return nil }
        let key = password.md5()
        do {
            let aes = try AES(key: key, iv: file.IV)
            let text = try aes.decrypt([UInt8](codes))
            let decrypted = Data(hex: text.toHexString())
            return try JSONDecoder().decode([CoreOpen2FA_AccountData].self, from: decrypted)
        } catch {
            return nil
        }
    }
}

public enum BackupWriter {
    public static let iterations = 600_000
    public static let backupAAD = Data("open2fa.backup.v8".utf8)

    public static func seal(accounts: [AccountData], password: String) async throws -> AccountsFileStruct {
        let salt = try FileCrypto.randomBytes(16)
        let key = try await FileCrypto.deriveKey(password: password, salt: salt, iterations: iterations)
        let sealed = try FileCrypto.seal(plaintext: try JSONEncoder().encode(accounts), key: key, aad: backupAAD)
        return AccountsFileStruct(
            exportKDF: ExportKDF(iterations: iterations, salt: salt.base64EncodedString()),
            iv: [UInt8](sealed.iv),
            accounts: sealed.ciphertext
        )
    }
}
