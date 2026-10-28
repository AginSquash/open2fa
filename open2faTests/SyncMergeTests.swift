import XCTest
@testable import open2fa

final class SyncMergeTests: XCTestCase {
    func testIncomingPrefersTheNewerRow() {
        let older = row("a", at: 10)
        let newer = row("a", at: 20)
        let local = [older.id: older]
        let taken = SyncMerge.incoming(remote: [newer], deletedIDs: [], local: { local[$0] }, now: Date(timeIntervalSince1970: 30))
        XCTAssertEqual(taken, [newer])
        let skipped = SyncMerge.incoming(remote: [older], deletedIDs: [], local: { [newer.id: newer][$0] }, now: Date())
        XCTAssertTrue(skipped.isEmpty)
        let fresh = row("b", at: 1)
        XCTAssertEqual(SyncMerge.incoming(remote: [fresh], deletedIDs: [], local: { _ in nil }, now: Date()), [fresh])
    }

    func testIncomingDelete() {
        let now = Date(timeIntervalSince1970: 100)
        let local = row("a", at: 10)
        let deleted = SyncMerge.incoming(remote: [], deletedIDs: ["a"], local: { $0 == "a" ? local : nil }, now: now)
        XCTAssertEqual(deleted.count, 1)
        XCTAssertTrue(deleted[0].isDeleted)
        XCTAssertEqual(deleted[0].iv, Data())
        XCTAssertEqual(deleted[0].accountData, Data())
        XCTAssertFalse(deleted[0].needsSync)
        XCTAssertEqual(deleted[0].modifiedAt, now)
        let none = SyncMerge.incoming(remote: [], deletedIDs: ["missing"], local: { _ in nil }, now: now)
        XCTAssertTrue(none.isEmpty)
    }

    func testSavedAndResolve() {
        let local = row("a", at: 10)
        let saved = SyncMerge.saved([("a", Data("tag".utf8))], local: { $0 == "a" ? local : nil })
        XCTAssertEqual(saved.first?.systemFields, Data("tag".utf8))
        XCTAssertEqual(saved.first?.needsSync, false)
        XCTAssertTrue(SyncMerge.saved([("missing", Data())], local: { _ in nil }).isEmpty)

        let remote = row("a", at: 5, fields: Data("server".utf8))
        if case .takeRemote(let taken) = SyncMerge.resolve(local: nil, remote: remote) {
            XCTAssertEqual(taken, remote)
        } else { XCTFail("expected takeRemote") }
        if case .keepLocal(let kept) = SyncMerge.resolve(local: local, remote: remote) {
            XCTAssertEqual(kept.systemFields, Data("server".utf8))
            XCTAssertTrue(kept.needsSync)
        } else { XCTFail("expected keepLocal") }
        let newerRemote = row("a", at: 10, fields: Data("new".utf8))
        if case .takeRemote(let taken) = SyncMerge.resolve(local: local, remote: newerRemote) {
            XCTAssertEqual(taken.systemFields, Data("new".utf8))
        } else { XCTFail("expected takeRemote") }
    }

    private func row(_ id: String, at time: TimeInterval, fields: Data? = nil) -> AccountRecord {
        AccountRecord(id: id, iv: Data([1]), accountData: Data([2]), cipherVersion: 2, isDeleted: false,
                      modifiedAt: Date(timeIntervalSince1970: time), systemFields: fields, needsSync: false)
    }
}
