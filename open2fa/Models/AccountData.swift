import Foundation

extension AccountData {
    init?(record: AccountRecord, cm: CryptoService) {
        guard record.isLive else { return nil }
        guard let decrypted = cm.decrypt(iv: record.iv, payload: record.accountData, cipherVersion: record.cipherVersion, aad: Data(record.id.utf8)),
              let decoded = try? JSONDecoder().decode(AccountData.self, from: decrypted),
              decoded.id == record.id else { return nil }
        self = decoded
    }
}
