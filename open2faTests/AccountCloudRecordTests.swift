import XCTest
import CloudKit
@testable import open2fa

final class AccountCloudRecordTests: XCTestCase {
    func testRoundTrip() throws {
        let account = sample("acc")
        let decoded = try AccountCloudRecord.decode(AccountCloudRecord.makeRecord(account))
        XCTAssertEqual(decoded.id, account.id)
        XCTAssertEqual(decoded.iv, account.iv)
        XCTAssertEqual(decoded.accountData, account.accountData)
        XCTAssertEqual(decoded.cipherVersion, 2)
        XCTAssertFalse(decoded.isDeleted)
        XCTAssertEqual(decoded.modifiedAt, account.modifiedAt)
        XCTAssertFalse(decoded.needsSync)
        XCTAssertFalse(decoded.systemFields?.isEmpty ?? true)
    }

    func testLegacyDefaultsRequireActualCiphertext() throws {
        let record = CKRecord(recordType: AccountCloudRecord.recordType, recordID: AccountCloudRecord.recordID("name"))
        XCTAssertThrowsError(try AccountCloudRecord.decode(record))
        record["iv"] = Data(repeating: 1, count: 16) as CKRecordValue
        record["account_data"] = Data(repeating: 2, count: 18) as CKRecordValue
        let decoded = try AccountCloudRecord.decode(record)
        XCTAssertEqual(decoded.id, "name")
        XCTAssertEqual(decoded.modifiedAt, .distantPast)
        XCTAssertEqual(decoded.cipherVersion, 1)
        XCTAssertFalse(decoded.isDeleted)
    }

    func testRejectsForeignIdentityAndMalformedFields() throws {
        let valid = sample("kept")
        let invalid: [(String, CKRecordValue)] = [
            ("id", "other" as CKRecordValue), ("iv", Data() as CKRecordValue),
            ("account_data", Data() as CKRecordValue), ("modifiedAt", "yesterday" as CKRecordValue),
            ("cipherVersion", 3 as NSNumber), ("cipherVersion", true as NSNumber), ("isDeleted", 2 as NSNumber)
        ]
        for (field, value) in invalid {
            let record = AccountCloudRecord.makeRecord(valid)
            record[field] = value
            XCTAssertThrowsError(try AccountCloudRecord.decode(record), field)
        }
        let wrongType = CKRecord(recordType: "Other", recordID: AccountCloudRecord.recordID("kept"))
        let wrongZone = CKRecord(recordType: AccountCloudRecord.recordType, recordID: CKRecord.ID(recordName: "kept"))
        XCTAssertThrowsError(try AccountCloudRecord.decode(wrongType))
        XCTAssertThrowsError(try AccountCloudRecord.decode(wrongZone))
    }

    func testSystemFieldsCannotRedirectAnUpload() {
        let fields = AccountCloudRecord.encodeSystemFields(AccountCloudRecord.makeRecord(sample("other")))
        var account = sample("local")
        account.systemFields = fields
        let record = AccountCloudRecord.makeRecord(account)
        XCTAssertEqual(record.recordID, AccountCloudRecord.recordID("local"))
        XCTAssertEqual(record.recordType, "AccountObject")
    }

    private func sample(_ id: String) -> AccountRecord {
        AccountRecord(id: id, iv: Data(repeating: 1, count: 12), accountData: Data(repeating: 2, count: 30),
                      cipherVersion: 2, isDeleted: false, modifiedAt: Date(timeIntervalSince1970: 50), needsSync: true)
    }
}
