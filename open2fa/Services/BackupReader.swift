import Foundation
import CryptoSwift

enum BackupReadError: Error, Equatable {
    case wrongFormat
    case wrongPassword
}

/// Decrypts `.o2fa` backups (v8, v7, legacy MD5-AES) without UI.
enum BackupReader {
    static func accounts(from data: Data, password: String) async throws -> [AccountData] {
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
            guard kdf.iterations == VaultService.iterations,
                  let salt = Data(base64Encoded: kdf.salt),
                  let accountsEncrypted = file.accounts,
                  let key = try? await CryptoService.deriveKey(password: password, salt: salt, iterations: kdf.iterations) else {
                throw BackupReadError.wrongPassword
            }
            let crypto = CryptoService(key: key)
            defer { crypto.wipe() }
            guard let decrypted = crypto.decrypt(iv: Data(file.iv), payload: accountsEncrypted,
                                                 cipherVersion: KDFParams.current.cipherVersion, aad: VaultService.backupAAD),
                  let accounts = try? JSONDecoder().decode([AccountData].self, from: decrypted) else {
                throw BackupReadError.wrongPassword
            }
            return accounts
        }

        guard let publicData = file.publicEncryptData else { throw BackupReadError.wrongFormat }
        let params = publicData.kdfParams
        guard KDFParams.isAllowed(params),
              let salt = CryptoService.saltData(stored: publicData.salt, isBase64: params.saltIsBase64),
              let key = try? await CryptoService.deriveKey(password: password, salt: salt, iterations: params.iterations) else {
            throw BackupReadError.wrongPassword
        }
        let crypto = CryptoService(key: key)
        defer { crypto.wipe() }

        if let accountsEncrypted = file.accounts {
            let cipher = file.accountsCipherVersion ?? params.cipherVersion
            guard let decrypted = crypto.decrypt(iv: Data(file.iv), payload: accountsEncrypted, cipherVersion: cipher),
                  let accounts = try? JSONDecoder().decode([AccountData].self, from: decrypted) else {
                throw BackupReadError.wrongPassword
            }
            return accounts
        }

        guard crypto.openKVC(iv: publicData.iv_kvc, kvc: publicData.kvc) else { throw BackupReadError.wrongPassword }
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
