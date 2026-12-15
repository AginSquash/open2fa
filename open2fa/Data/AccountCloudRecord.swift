import CoreFoundation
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

    static func isAccount(_ id: CKRecord.ID, type: String) -> Bool {
        type == recordType && id.zoneID == zoneID && id != CloudFenceState.recordID
    }

    static func makeRecord(_ account: AccountRecord) -> CKRecord {
        let expectedID = recordID(account.id)
        let stored = restore(account.systemFields)
        let record: CKRecord
        if let stored, stored.recordType == recordType, stored.recordID == expectedID {
            record = stored
        } else {
            record = CKRecord(recordType: recordType, recordID: expectedID)
        }
        record[Field.id] = account.id as CKRecordValue
        record[Field.iv] = account.iv as CKRecordValue
        record[Field.accountData] = account.accountData as CKRecordValue
        record[Field.cipherVersion] = account.cipherVersion as CKRecordValue
        record[Field.isDeleted] = account.isDeleted as CKRecordValue
        record[Field.modifiedAt] = account.modifiedAt as CKRecordValue
        return record
    }

    enum InvalidRecord: String, Error {
        case wrongTypeOrZone, inconsistentID, invalidCipher, invalidDeletion, invalidTimestamp, incompleteCiphertext
    }

    static func decode(_ record: CKRecord) throws -> AccountRecord {
        guard record.recordType == recordType, record.recordID.zoneID == zoneID else { throw InvalidRecord.wrongTypeOrZone }
        let id = record.recordID.recordName
        guard !id.isEmpty else { throw InvalidRecord.inconsistentID }
        if let field = record[Field.id] {
            guard let stored = field as? String, stored.utf8.elementsEqual(id.utf8) else { throw InvalidRecord.inconsistentID }
        }
        // IceCream omitted the encryption version and the modified date on older records.
        let version: Int
        if let field = record[Field.cipherVersion] {
            guard let value = field as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                  !CFNumberIsFloatType(value), value == 1 || value == 2 else { throw InvalidRecord.invalidCipher }
            version = value.intValue
        } else { version = 1 }
        let deleted: Bool
        if let field = record[Field.isDeleted] {
            guard let value = field as? NSNumber, value == 0 || value == 1 else { throw InvalidRecord.invalidDeletion }
            deleted = value.boolValue
        } else { deleted = false }
        let modified: Date
        if let field = record[Field.modifiedAt] {
            guard let date = field as? Date, date.timeIntervalSinceReferenceDate.isFinite else { throw InvalidRecord.invalidTimestamp }
            modified = date
        } else { modified = record.modificationDate ?? .distantPast }
        let iv = record[Field.iv] as? Data
        let payload = record[Field.accountData] as? Data
        if !deleted {
            guard let iv, iv.count == (version == 1 ? 16 : 12), let payload, payload.count > 16 else {
                throw InvalidRecord.incompleteCiphertext
            }
        } else if (record[Field.iv] != nil && iv == nil) || (record[Field.accountData] != nil && payload == nil) {
            throw InvalidRecord.incompleteCiphertext
        }
        return AccountRecord(id: id, iv: iv ?? Data(), accountData: payload ?? Data(), cipherVersion: version,
                             isDeleted: deleted, modifiedAt: modified, systemFields: encodeSystemFields(record), needsSync: false)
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
