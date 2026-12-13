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
        let result = await sync.handleRemoteNotification([:])
        XCTAssertEqual(result, .noData)
    }

    func testPushAllMarksRows() throws {
        let quiet = AccountRecord(id: "q", iv: Data([1]), accountData: Data([2]), cipherVersion: 2, isDeleted: false, needsSync: false)
        let pending = AccountRecord(id: "p", iv: Data([1]), accountData: Data([3]), cipherVersion: 2, isDeleted: false, needsSync: true)
        try env.storage.upsert([quiet, pending])
        let sync = SyncCoordinator(storage: env.storage, cloud: env.cloud, syncingEnabled: false)
        sync.pushAll()
        XCTAssertTrue(try env.storage.accounts().allSatisfy(\.needsSync))
    }

    func testNewRowIsScheduledWithoutRestartAndLateSaveLeavesDeletePending() async throws {
        var session = try TestVault.fastSession(storage: env.storage)
        session.header.authenticate(dek: session.dek)
        try env.storage.saveVaultHeader(session.header)
        let repository = AccountRepository(storage: env.storage)
        repository.bind(session) {}
        let outgoing = OutgoingAccountChanges(storage: env.storage)
        let peer = VaultStore(inMemory: true)
        let binding = try CloudBinding(accountID: env.cloud.accountID, dek: session.dek, header: session.header)
        try env.storage.persistCloudBinding(binding, replacing: session.header)
        try peer.persistCloudBinding(binding, replacing: nil, with: session.header)
        let inbox = CloudInbox(storage: peer)
        let account = Sample.totp()
        let wake = XCTNSNotificationExpectation(name: .vaultPendingAccountsDidChange, object: env.storage)
        wake.handler = { notification in
            notification.userInfo?[VaultStore.pendingIDsKey] as? [String] == [account.id]
        }
        try repository.add(account)
        await fulfillment(of: [wake], timeout: 1)
        let sent = try XCTUnwrap(outgoing.prepare(ids: [account.id], binding: binding).records.first)
        try inbox.receive(modifications: [sent], deletions: [], scope: binding.stateIdentifier, session: session)
        let reader = AccountRepository(storage: peer)
        reader.bind(session) {}
        XCTAssertEqual(try reader.account(id: account.id)?.name, account.name)

        let response = TestGate()
        let acknowledgement = Task {
            await response.pause()
            return try outgoing.saved(sent)
        }
        await response.waitForArrival()
        defer { response.release() }
        try repository.delete(id: account.id)
        response.release()
        let stillPending = try await acknowledgement.value
        XCTAssertTrue(stillPending)
        let tombstone = try XCTUnwrap(outgoing.prepare(ids: [account.id], binding: binding).records.first)
        XCTAssertFalse(try outgoing.saved(tombstone))
        XCTAssertTrue(try env.storage.pendingAccounts().isEmpty)
    }

    func testAccountStatus() async {
        let sync = SyncCoordinator(storage: env.storage, cloud: env.cloud, syncingEnabled: false)
        env.cloud.accountStatus = .available
        await sync.refreshAccountStatus()
        XCTAssertEqual(sync.accountStatus, .available)
        env.cloud.error = URLError(.notConnectedToInternet)
        await sync.refreshAccountStatus()
        XCTAssertNil(sync.accountStatus)
    }
}
