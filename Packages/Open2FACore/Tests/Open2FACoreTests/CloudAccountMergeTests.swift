import XCTest
import Open2FACore

final class CloudAccountMergeTests: XCTestCase {
    private let early = Date(timeIntervalSince1970: 1_000)
    private let late = Date(timeIntervalSince1970: 2_000)

    func testConsistentClocksSelectNewerMetadataAndRetainLargestHOTPCounter() {
        var local = AccountData(type: .HOTP, name: "test", issuer: "", secret: Data([1]), counter: 8)
        local.modified_date = early
        var remote = local
        remote.counter = 4
        remote.name = "renamed"
        remote.modified_date = late
        let result = CloudAccountMerge.resolve(local: local, remote: remote, pending: false, localModified: early, remoteModified: late)
        XCTAssertEqual(result.account.name, "renamed")
        XCTAssertEqual(result.account.counter, 8)
        XCTAssertFalse(result.needsReview)
        remote.secret = Data([99])
        let changedSecret = CloudAccountMerge.resolve(local: local, remote: remote, pending: false, localModified: early, remoteModified: late)
        XCTAssertEqual(changedSecret.account.counter, 4)
    }

    func testDirtyLocalEditKeepsNameAndAdoptsHigherCounter() {
        var local = AccountData(type: .HOTP, name: "test", issuer: "", secret: Data([1]), counter: 1)
        local.modified_date = early
        var remote = local
        remote.name = "conflicting edit"
        remote.counter = 9
        remote.modified_date = late
        let result = CloudAccountMerge.resolve(local: local, remote: remote, pending: true, localModified: early, remoteModified: late)
        XCTAssertEqual(result.account.name, local.name)
        XCTAssertEqual(result.account.counter, 9)
        XCTAssertTrue(result.needsReview)
    }

    func testUntrustedOuterClockCannotOverwriteLocalEdit() {
        var local = AccountData(name: "test", issuer: "", secret: Data([1]))
        local.modified_date = late
        var remote = local
        remote.name = "stale"
        remote.modified_date = early
        let result = CloudAccountMerge.resolve(local: local, remote: remote, pending: false, localModified: early, remoteModified: late)
        XCTAssertEqual(result.account, local)
        XCTAssertTrue(result.needsReview)
        remote.modified_date = local.modified_date
        let equal = CloudAccountMerge.resolve(local: local, remote: remote, pending: false, localModified: early, remoteModified: late)
        XCTAssertEqual(equal.account, local)
        XCTAssertTrue(equal.needsReview)
    }
}
