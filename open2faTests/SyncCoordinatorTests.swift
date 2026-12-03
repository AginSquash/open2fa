import XCTest
@testable import open2fa

@MainActor
final class SyncCoordinatorTests: AppTestCase {
    func testDisabledSyncIsIdle() async {
        let sync = SyncCoordinator(storage: env.storage, cloud: env.cloud, syncingEnabled: false)
        sync.startIfEnabled()
        await sync.startVerified(pull: true)
        sync.pull()
        sync.stop()
        XCTAssertFalse(sync.handleRemoteNotification([:]))
    }

    func testPushAllMarksRows() throws {
        let quiet = AccountRecord(id: "q", iv: Data([1]), accountData: Data([2]), cipherVersion: 2, isDeleted: false, needsSync: false)
        let pending = AccountRecord(id: "p", iv: Data([1]), accountData: Data([3]), cipherVersion: 2, isDeleted: false, needsSync: true)
        try env.storage.upsert([quiet, pending])
        let sync = SyncCoordinator(storage: env.storage, cloud: env.cloud, syncingEnabled: false)
        sync.pushAll()
        XCTAssertTrue(try env.storage.accounts().allSatisfy(\.needsSync))
    }

    func testRemoteDeleteAndStatus() async {
        let sync = SyncCoordinator(storage: env.storage, cloud: env.cloud, syncingEnabled: false)
        try? await sync.deleteRemoteData()
        XCTAssertEqual(env.cloud.deleteAccountsCount, 1)
        XCTAssertEqual(env.cloud.deleteMetadataCount, 1)
        env.cloud.accountStatus = .available
        await sync.refreshAccountStatus()
        XCTAssertEqual(sync.accountStatus, .available)
        env.cloud.error = URLError(.notConnectedToInternet)
        await sync.refreshAccountStatus()
        XCTAssertNil(sync.accountStatus)
        do {
            try await sync.deleteRemoteData()
            XCTFail("expected the fake error")
        } catch is URLError {} catch { XCTFail("\(error)") }
    }
}
