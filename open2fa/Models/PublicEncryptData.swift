import Foundation
import CloudKit

extension PublicEncryptData {
    func canRecover(with crypto: CryptoService) -> Bool {
        kdfParams == .legacy && crypto.openKVC(iv: iv_kvc, kvc: kvc)
    }

    var record: CKRecord {
        let record = CKRecord(recordType: Self.RecordKeys.type.rawValue)
        record[Self.RecordKeys.salt.rawValue] = salt
        record[Self.RecordKeys.iv_kvc.rawValue] = iv_kvc
        record[Self.RecordKeys.kvc.rawValue] = kvc
        record[Self.RecordKeys.kdfVersion.rawValue] = kdfVersion as NSNumber
        record[Self.RecordKeys.kdfIterations.rawValue] = kdfIterations as NSNumber
        record[Self.RecordKeys.cipherVersion.rawValue] = cipherVersion as NSNumber
        record[Self.RecordKeys.saltIsBase64.rawValue] = saltIsBase64 as NSNumber
        return record
    }
}

extension PublicEncryptData {
    init?(from record: CKRecord) {
        guard
            let salt = record[Self.RecordKeys.salt.rawValue] as? String,
            let iv = record[Self.RecordKeys.iv_kvc.rawValue] as? [UInt8],
            let kvc = record[Self.RecordKeys.kvc.rawValue] as? Data
        else { return nil }
        let params = KDFParams(
            version: (record[Self.RecordKeys.kdfVersion.rawValue] as? NSNumber)?.intValue ?? KDFParams.legacy.version,
            iterations: (record[Self.RecordKeys.kdfIterations.rawValue] as? NSNumber)?.intValue ?? KDFParams.legacy.iterations,
            cipherVersion: (record[Self.RecordKeys.cipherVersion.rawValue] as? NSNumber)?.intValue ?? KDFParams.legacy.cipherVersion,
            saltIsBase64: (record[Self.RecordKeys.saltIsBase64.rawValue] as? NSNumber)?.boolValue ?? false
        )
        guard KDFParams.isAllowed(params) else { return nil }
        self.init(salt: salt, iv_kvc: iv, kvc: kvc, params: params)
    }
}
