import Foundation
import CloudKit

/// IceCream wrote `AccountObject` records as bytes (not assets) in zone `AccountObjectsZone`.
/// `modifiedAt` is an extra field old clients ignore. Missing it falls back to the server date.
enum AccountCloudRecord {
    static let recordType = "AccountObject"
    static let zoneID = CKRecordZone.ID(zoneName: "AccountObjectsZone")

    enum Field {
        static let id = "id"
        static let iv = "iv"
        static let accountData = "account_data"
        static let cipherVersion = "cipherVersion"
        static let isDeleted = "isDeleted"
        static let modifiedAt = "modifiedAt"
    }

    static func recordID(_ id: String) -> CKRecord.ID {
        CKRecord.ID(recordName: id, zoneID: zoneID)
    }

    static func makeRecord(_ account: AccountRecord) -> CKRecord {
        let record = restore(account.systemFields) ?? CKRecord(recordType: recordType, recordID: recordID(account.id))
        record[Field.id] = account.id as CKRecordValue
        record[Field.iv] = account.iv as CKRecordValue
        record[Field.accountData] = account.accountData as CKRecordValue
        record[Field.cipherVersion] = account.cipherVersion as CKRecordValue
        record[Field.isDeleted] = account.isDeleted as CKRecordValue
        record[Field.modifiedAt] = account.modifiedAt as CKRecordValue
        return record
    }

    static func decode(_ record: CKRecord) -> AccountRecord {
        let id = (record[Field.id] as? String) ?? record.recordID.recordName
        let modified = (record[Field.modifiedAt] as? Date) ?? record.modificationDate ?? .distantPast
        return AccountRecord(
            id: id,
            iv: record[Field.iv] as? Data ?? Data(),
            accountData: record[Field.accountData] as? Data ?? Data(),
            cipherVersion: record[Field.cipherVersion] as? Int ?? 1,
            isDeleted: record[Field.isDeleted] as? Bool ?? false,
            modifiedAt: modified,
            systemFields: encodeSystemFields(record),
            needsSync: false
        )
    }

    static func encodeSystemFields(_ record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    private static func restore(_ data: Data?) -> CKRecord? {
        guard let data, !data.isEmpty else { return nil }
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        let record = CKRecord(coder: coder)
        coder.finishDecoding()
        return record
    }
}
