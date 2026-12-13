import Foundation
import CryptoSwift

public enum BackupReadError: Error, Equatable, Sendable {
    case wrongFormat
    case unsupportedVersion
    case wrongPassword
    case tooLarge
}

public struct DecodedBackup: Sendable {
    public let accounts: [AccountData]
    public let skipped: Int
    public let isLegacy: Bool
}

public enum BackupReader {
    public static let byteLimit = 32 * 1024 * 1024

    public static func accounts(from data: Data, password: String) async throws -> [AccountData] {
        try await read(data, password: password).accounts
    }

    public static func read(_ data: Data, password: String) async throws -> DecodedBackup {
        guard data.count <= byteLimit else { throw BackupReadError.tooLarge }
        struct Version: Decodable { let core_version: String }
        let decoder = JSONDecoder()
        guard let version = try? decoder.decode(Version.self, from: data),
              let first = version.core_version.split(separator: ".").first,
              let major = Int(first) else { throw BackupReadError.wrongFormat }
        switch major {
        case 1...6:
            guard let file = try? decoder.decode(CodesFile_legacy.self, from: data),
                  let codes = file.codes, !codes.isEmpty, codes.count.isMultiple(of: AES.blockSize),
                  file.IV.utf8.count == AES.blockSize else { throw BackupReadError.wrongFormat }
            let bytes: [UInt8]
            do { bytes = try AES(key: password.md5(), iv: file.IV).decrypt([UInt8](codes)) }
            catch { throw BackupReadError.wrongPassword }
            // CBC has no authenticator. Invalid padding or undecodable plaintext can also indicate a wrong password.
            guard let values = try? decoder.decode([Lossy<CoreOpen2FA_AccountData>].self, from: Data(bytes)) else {
                throw BackupReadError.wrongPassword
            }
            return rows(values.compactMap { $0.value.flatMap(AccountData.init) }, total: values.count, legacy: true)
        case 7, 8:
            guard let file = try? decoder.decode(AccountsFileStruct.self, from: data) else { throw BackupReadError.wrongFormat }
            let plain: Data
            if major == 8 {
                guard let kdf = file.exportKDF, file.publicEncryptData == nil, kdf.iterations == BackupWriter.iterations,
                      let salt = Data(base64Encoded: kdf.salt), salt.count == 16,
                      file.iv.count == 12, let payload = file.accounts, payload.count > 16,
                      file.accountsCipherVersion == nil || file.accountsCipherVersion == 2 else { throw BackupReadError.wrongFormat }
                let key = try await FileCrypto.deriveKey(password: password, salt: salt, iterations: kdf.iterations)
                guard let opened = FileCrypto.open(iv: Data(file.iv), payload: payload, key: key,
                                                   cipherVersion: 2, aad: BackupWriter.backupAAD) else { throw BackupReadError.wrongPassword }
                plain = opened
            } else {
                guard file.exportKDF == nil, let metadata = file.publicEncryptData, KDFParams.isAllowed(metadata.kdfParams),
                      let salt = FileCrypto.saltData(stored: metadata.salt, isBase64: metadata.saltIsBase64),
                      !salt.isEmpty else { throw BackupReadError.wrongFormat }
                let key = try await FileCrypto.deriveKey(password: password, salt: salt, iterations: metadata.kdfIterations)
                if let payload = file.accounts {
                    let cipher = file.accountsCipherVersion ?? metadata.cipherVersion
                    guard (cipher == 1 || cipher == 2), !file.iv.isEmpty, cipher != 2 || file.iv.count == 12,
                          payload.count > 16 else { throw BackupReadError.wrongFormat }
                    guard let opened = FileCrypto.open(iv: Data(file.iv), payload: payload, key: key, cipherVersion: cipher, aad: nil)
                    else { throw BackupReadError.wrongPassword }
                    plain = opened
                } else {
                    guard !metadata.iv_kvc.isEmpty, metadata.kvc.count > 16 else { throw BackupReadError.wrongFormat }
                    guard let kvc = FileCrypto.open(iv: Data(metadata.iv_kvc), payload: metadata.kvc, key: key, cipherVersion: 1, aad: nil)
                    else { throw BackupReadError.wrongPassword }
                    guard (try? decoder.decode(AccountData.self, from: kvc)) != nil else { throw BackupReadError.wrongFormat }
                    return rows([], total: 0, legacy: false)
                }
            }
            guard let values = try? decoder.decode([Lossy<AccountData>].self, from: plain) else { throw BackupReadError.wrongFormat }
            return rows(values.compactMap(\.value), total: values.count, legacy: false)
        default:
            throw BackupReadError.unsupportedVersion
        }
    }

    private struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) { value = try? Value(from: decoder) }
    }

    private static func rows(_ decoded: [AccountData], total: Int, legacy: Bool) -> DecodedBackup {
        let valid = decoded.filter { (try? $0.validateOTP()) != nil }
        return DecodedBackup(accounts: valid, skipped: total - valid.count, isLegacy: legacy)
    }
}

public enum BackupWriter {
    public static let iterations = 600_000
    public static let backupAAD = Data("open2fa.backup.v8".utf8)

    public enum WriteError: Error, Equatable { case tooLarge }

    /// The JSON envelope, including Base64 expansion, must fit in the reader.
    public static func export(accounts: [AccountData], password: String) async throws -> Data {
        let envelope = try await seal(accounts: accounts, password: password)
        return try checked(JSONEncoder().encode(envelope))
    }

    static func checked(_ data: Data) throws -> Data {
        guard data.count <= BackupReader.byteLimit else { throw WriteError.tooLarge }
        return data
    }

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
