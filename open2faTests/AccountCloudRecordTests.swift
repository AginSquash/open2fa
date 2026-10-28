import XCTest
import CloudKit
@testable import open2fa

final class AccountCloudRecordTests: XCTestCase {
    func testRoundTrip() {
        let account = AccountRecord(id: "acc", iv: Data([1, 2]), accountData: Data([3, 4]), cipherVersion: 2,
                                    isDeleted: false, modifiedAt: Date(timeIntervalSince1970: 50), needsSync: true)
        let decoded = AccountCloudRecord.decode(AccountCloudRecord.makeRecord(account))
        XCTAssertEqual(decoded.id, account.id)
        XCTAssertEqual(decoded.iv, account.iv)
        XCTAssertEqual(decoded.accountData, account.accountData)
        XCTAssertEqual(decoded.cipherVersion, 2)
        XCTAssertFalse(decoded.isDeleted)
        XCTAssertEqual(decoded.modifiedAt, account.modifiedAt)
        XCTAssertFalse(decoded.needsSync)
        XCTAssertFalse(decoded.systemFields?.isEmpty ?? true)
    }

    func testDecodeFallbacks() {
        let record = CKRecord(recordType: AccountCloudRecord.recordType, recordID: AccountCloudRecord.recordID("name"))
        let decoded = AccountCloudRecord.decode(record)
        XCTAssertEqual(decoded.id, "name")
        XCTAssertEqual(decoded.modifiedAt, .distantPast)
        XCTAssertEqual(decoded.cipherVersion, 1)
        XCTAssertFalse(decoded.isDeleted)
        XCTAssertEqual(decoded.iv, Data())
        XCTAssertEqual(decoded.accountData, Data())
    }

    func testSystemFieldsKeepRecordID() {
        let other = AccountRecord(id: "kept", iv: Data([9]), accountData: Data([8]), cipherVersion: 2, isDeleted: true, modifiedAt: Date())
        let fields = AccountCloudRecord.encodeSystemFields(AccountCloudRecord.makeRecord(other))
        var account = AccountRecord(id: "ignored", iv: Data([1]), accountData: Data([2]), cipherVersion: 2, isDeleted: false)
        account.systemFields = fields
        let record = AccountCloudRecord.makeRecord(account)
        XCTAssertEqual(record.recordID.recordName, "kept")
    }

    func testSchema() {
        let id = AccountCloudRecord.recordID("row")
        XCTAssertEqual(id.zoneID.zoneName, "AccountObjectsZone")
        XCTAssertEqual(AccountCloudRecord.recordType, "AccountObject")
    }
}
