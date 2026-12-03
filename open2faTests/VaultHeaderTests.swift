import XCTest
import CloudKit
@testable import open2fa

final class VaultHeaderTests: XCTestCase {
    func testWrapAndCheck() throws {
        let dek = Data(repeating: 0x11, count: 32)
        let kek = Data(repeating: 0x22, count: 32)
        let header = try make(dek: dek, kek: kek)
        XCTAssertEqual(header.unwrapDEK(kek: kek), dek)
        XCTAssertNil(header.unwrapDEK(kek: Data(repeating: 0x33, count: 32)))
        XCTAssertTrue(header.dekMatches(dek))
        XCTAssertFalse(header.dekMatches(try CryptoService.randomBytes(32)))
    }

    func testLegacyWrap() throws {
        let dek = Data(repeating: 0x11, count: 32)
        let legacy = Data(repeating: 0x44, count: 32)
        var header = try make(dek: dek, kek: Data(repeating: 0x22, count: 32))
        XCTAssertNil(header.unwrapLegacyKey(dek: dek))
        header.legacyWrapped = try VaultHeader.makeLegacyWrapped(legacy, dek: dek)
        XCTAssertEqual(header.unwrapLegacyKey(dek: dek), legacy)
        header.legacyWrapped = nil
        XCTAssertNil(header.unwrapLegacyKey(dek: dek))
    }

    func testSupportFlags() throws {
        var header = try make(dek: Data(repeating: 1, count: 32), kek: Data(repeating: 2, count: 32))
        XCTAssertTrue(header.isSupported)
        header.formatVersion = 3
        XCTAssertFalse(header.isSupported)
        header.formatVersion = VaultHeader.currentFormat
        header.minReaderVersion = 3
        XCTAssertFalse(header.isSupported)
        header.minReaderVersion = VaultHeader.currentFormat
        header.iterations = 4096
        XCTAssertFalse(header.isSupported)
    }

    func testCodableAndCloudKit() throws {
        let header = try make(dek: Data(repeating: 1, count: 32), kek: Data(repeating: 2, count: 32))
        let decoded = try JSONDecoder().decode(VaultHeader.self, from: JSONEncoder().encode(header))
        XCTAssertEqual(decoded, header)

        let record = CKRecord(recordType: VaultHeader.recordType, recordID: CKRecord.ID(recordName: VaultHeader.recordName))
        try header.fill(record)
        XCTAssertEqual(VaultHeader(record: record), header)
        XCTAssertEqual(try CloudKitService.checkedHeader(record), header)
        let empty = CKRecord(recordType: VaultHeader.recordType, recordID: CKRecord.ID(recordName: "other"))
        XCTAssertNil(VaultHeader(record: empty))
        var unsupported = header
        unsupported.formatVersion = 3
        let bad = CKRecord(recordType: VaultHeader.recordType, recordID: CKRecord.ID(recordName: "bad"))
        try unsupported.fill(bad)
        XCTAssertNil(VaultHeader(record: bad))
        try unsupported.fill(record)
        XCTAssertThrowsError(try CloudKitService.checkedHeader(record))
        record["payload"] = Data([0]) as CKRecordValue
        XCTAssertThrowsError(try CloudKitService.checkedHeader(record))
    }

    func testCloudQueryCollectsAllPagesAndPropagatesItemFailures() async throws {
        let first = CKRecord(recordType: "PublicEncryptData")
        let second = CKRecord(recordType: "PublicEncryptData")
        let page: CloudKitService.RecordPage<Int> = ([(first.recordID, .success(first))], 1)
        let records = try await CloudKitService.collectRecords(first: page) { cursor in
            XCTAssertEqual(cursor, 1)
            return ([(second.recordID, .success(second))], nil)
        }
        XCTAssertEqual(records.map(\.recordID), [first.recordID, second.recordID])
        do {
            _ = try await CloudKitService.collectRecords(first: page) { _ in
                ([(second.recordID, .failure(CKError(.networkFailure)))], nil)
            }
            XCTFail("incomplete query must retry")
        } catch let error as CKError {
            XCTAssertEqual(error.code, .networkFailure)
        }
    }

    private func make(dek: Data, kek: Data) throws -> VaultHeader {
        VaultHeader(iterations: VaultService.iterations, salt: Data(repeating: 9, count: 16),
                    wrappedDEK: try VaultHeader.makeWrappedDEK(dek, kek: kek), legacyWrapped: nil,
                    dekCheck: try VaultHeader.makeCheck(dek: dek))
    }
}
