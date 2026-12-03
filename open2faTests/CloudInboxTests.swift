import CloudKit
import XCTest
@testable import open2fa

@MainActor
final class CloudInboxTests: AppTestCase {
    func testFailedDurableReceiveCanBeRetriedAndLockedInputSurvivesRestart() throws {
        let url = env.folder.appendingPathComponent("cloud-inbox.store")
        let realm = env.folder.appendingPathComponent("missing.realm")
        let failedStore = VaultStore(inMemory: false, url: url, legacyRealmURL: realm, defaults: env.defaults) { checkpoint in
            if checkpoint == .receiveCloudBatch { throw CocoaError(.fileWriteOutOfSpace) }
        }.start()
        let (session, scope) = try bind(failedStore)
        let account = Sample.totp()
        let record = AccountCloudRecord.makeRecord(try row(account, session: session))
        let failedInbox = CloudInbox(storage: failedStore)
        XCTAssertThrowsError(try failedInbox.receive(modifications: [record], deletions: [], scope: scope))
        XCTAssertNil(try failedStore.account(id: account.id))

        let locked = VaultStore(inMemory: false, url: url, legacyRealmURL: realm, defaults: env.defaults).start()
        let inbox = CloudInbox(storage: locked)
        try inbox.drain(scope: scope, session: session)
        XCTAssertNil(try locked.account(id: account.id), "failed write unexpectedly advanced the durable input")
        try inbox.receive(modifications: [record], deletions: [], scope: scope)
        XCTAssertNil(try locked.account(id: account.id))

        let restarted = VaultStore(inMemory: false, url: url, legacyRealmURL: realm, defaults: env.defaults).start()
        let replay = CloudInbox(storage: restarted)
        XCTAssertEqual(try replay.awaitingDecryption(scope: scope), [account.id])
        try replay.drain(scope: scope, session: session)
        XCTAssertTrue(try replay.awaitingDecryption(scope: scope).isEmpty)
        let stored = try XCTUnwrap(restarted.account(id: account.id))
        XCTAssertEqual(decrypt(stored, session: session), account)
        try replay.receive(modifications: [record], deletions: [], scope: scope, session: session)
        XCTAssertEqual(try restarted.accounts().count, 1)
        XCTAssertFalse(try XCTUnwrap(restarted.account(id: account.id)).needsSync)
        XCTAssertTrue(try replay.heldPackets(scope: scope).isEmpty)
    }

    func testMalformedPacketAndHardDeletePreservePendingEditAndQuarantine() throws {
        let url = env.folder.appendingPathComponent("quarantine.store")
        let realm = env.folder.appendingPathComponent("absent.realm")
        let store = VaultStore(inMemory: false, url: url, legacyRealmURL: realm, defaults: env.defaults).start()
        let (session, scope) = try bind(store)
        let account = Sample.totp()
        let local = try row(account, session: session)
        try store.saveLocalChanges([local])
        let broken = AccountCloudRecord.makeRecord(local)
        broken[AccountCloudRecord.Field.id] = "mismatched-id" as CKRecordValue
        let deletion = (id: AccountCloudRecord.recordID(account.id), type: AccountCloudRecord.recordType)
        let inbox = CloudInbox(storage: store)
        try inbox.receive(modifications: [broken], deletions: [deletion], scope: scope, session: session)
        let surviving = try XCTUnwrap(store.account(id: account.id))
        XCTAssertEqual(surviving.accountData, local.accountData)
        XCTAssertTrue(surviving.needsSync)
        XCTAssertEqual(try inbox.heldPackets(scope: scope).count, 2)

        let reopened = VaultStore(inMemory: false, url: url, legacyRealmURL: realm, defaults: env.defaults).start()
        let replay = CloudInbox(storage: reopened)
        var acknowledged = surviving
        acknowledged.needsSync = false
        try reopened.upsert([acknowledged])
        try replay.drain(scope: scope, session: session)
        XCTAssertEqual(try reopened.account(id: account.id)?.accountData, local.accountData)
        let held = try replay.heldPackets(scope: scope)
        XCTAssertEqual(Set(held.map(\.reason)), ["inconsistentID", "disputedDeletion"])
        for packet in held { try replay.retry(packet: packet.token, scope: scope, session: session) }
        XCTAssertEqual(try replay.heldPackets(scope: scope).count, 2)
    }

    func testTombstonePropagatesToCleanDeviceAndCannotEraseDirtyAccount() throws {
        let (session, scope) = try bind(env.storage)
        let first = try row(Sample.totp(), session: session)
        let second = try row(Sample.totp(), session: session)
        try env.storage.upsert([first])
        try env.storage.saveLocalChanges([second])
        let tombstones = [first, second].map { row -> CKRecord in
            var gone = row
            gone.iv = Data()
            gone.accountData = Data()
            gone.isDeleted = true
            gone.modifiedAt = row.modifiedAt.addingTimeInterval(1)
            return AccountCloudRecord.makeRecord(gone)
        }
        let inbox = CloudInbox(storage: env.storage)
        try inbox.receive(modifications: tombstones, deletions: [], scope: scope, session: session)
        XCTAssertTrue(try XCTUnwrap(env.storage.account(id: first.id)).isDeleted)
        XCTAssertEqual(try env.storage.account(id: second.id)?.accountData, second.accountData)
        XCTAssertEqual(try inbox.heldPackets(scope: scope).map(\.recordID), [second.id])
    }

    func testIncomingHOTPDoesNotRewindCounterAndMergedResultIsQueued() throws {
        let (session, scope) = try bind(env.storage)
        var local = Sample.hotp(counter: 12)
        local.modified_date = Date(timeIntervalSince1970: 100)
        var remote = local
        remote.counter = 4
        remote.name = "renamed on other device"
        remote.modified_date = Date(timeIntervalSince1970: 200)
        try env.storage.upsert([row(local, session: session)])
        let record = AccountCloudRecord.makeRecord(try row(remote, session: session))
        let inbox = CloudInbox(storage: env.storage)
        try inbox.receive(modifications: [record], deletions: [], scope: scope, session: session)
        let stored = try XCTUnwrap(env.storage.account(id: local.id))
        let merged = try XCTUnwrap(decrypt(stored, session: session))
        XCTAssertEqual(merged.counter, 12)
        XCTAssertEqual(merged.name, remote.name)
        XCTAssertTrue(stored.needsSync)
        XCTAssertGreaterThan(stored.localRevision, 0)
    }

    private func bind(_ store: VaultStore) throws -> (VaultSession, String) {
        var session = try TestVault.fastSession(storage: store)
        session.header.authenticate(dek: session.dek)
        try store.saveVaultHeader(session.header)
        let binding = try CloudBinding(accountID: "test", dek: session.dek, header: session.header)
        try store.persistCloudBinding(binding, replacing: session.header)
        return (session, binding.stateIdentifier)
    }

    private func row(_ account: AccountData, session: VaultSession) throws -> AccountRecord {
        let crypto = CryptoService(key: session.dek)
        defer { crypto.wipe() }
        let update = try VaultService.reencrypted(account, crypto: crypto)
        return AccountRecord(id: account.id, iv: update.iv, accountData: update.accountData, cipherVersion: update.cipherVersion,
                             isDeleted: false, modifiedAt: account.modified_date)
    }

    private func decrypt(_ row: AccountRecord, session: VaultSession) -> AccountData? {
        let crypto = CryptoService(key: session.dek)
        defer { crypto.wipe() }
        return AccountData(record: row, cm: crypto)
    }
}
