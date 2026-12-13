import CloudKit
import XCTest
@testable import open2fa

@MainActor
final class CloudInboxTests: AppTestCase {
    func testGraceReturnDrainsPersistedPacketOnlyForVerifiedAccount() async throws {
        let app = AppModel(dependencies: env.dependencies)
        env.preferences.set(60, for: .lockTimeout)
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        try await app.connectCloud(password: TestVault.password)
        let sync = env.dependencies.sync
        let session = try XCTUnwrap(sync.openSession())
        let scope = try XCTUnwrap(sync.verified?.stateIdentifier)
        let first = Sample.totp(name: "server")
        app.noteScenePhase(.background)
        try sync.inbox.receive(modifications: [AccountCloudRecord.makeRecord(row(first, session: session))], deletions: [], scope: scope)
        XCTAssertNil(try env.storage.account(id: first.id))
        app.noteScenePhase(.active)
        await waitUntil { app.codes.accountData(id: first.id) != nil }
        XCTAssertTrue(try sync.inbox.awaitingDecryption(scope: scope).isEmpty)
        let second = Sample.totp(name: "other")
        app.noteScenePhase(.background)
        try sync.inbox.receive(modifications: [AccountCloudRecord.makeRecord(row(second, session: session))], deletions: [], scope: scope)
        env.cloud.accountID = "another"
        app.noteScenePhase(.active)
        await waitUntil { sync.verified == nil && app.codes.accountData(id: first.id) != nil }
        XCTAssertNil(try env.storage.account(id: second.id))
        XCTAssertEqual(try sync.inbox.awaitingDecryption(scope: scope), [second.id])
    }

    func testConflictingRecordIsNotOfferedEvenAfterRestartOrLateAcknowledgement() async throws {
        let path = env.folder.appendingPathComponent("two-stores.store")
        func open() -> VaultStore {
            VaultStore(inMemory: false, url: path, legacyRealmURL: env.folder.appendingPathComponent("none.realm"),
                       defaults: env.defaults).start()
        }
        let first = open()
        let (session, scope) = try bind(first)
        let binding = try XCTUnwrap(first.cloudBinding())
        env.cloud.accountID = binding.accountID
        env.cloud.header = session.header
        let peer = env.storage
        try peer.persistCloudBinding(binding, replacing: nil, with: session.header)
        let local = Sample.hotp(counter: 1)
        let other = Sample.totp()
        let repo = AccountRepository(storage: first)
        repo.resume(session)
        try repo.add(local)
        let outgoing = OutgoingAccountChanges(storage: first)
        let early = try XCTUnwrap(outgoing.prepare(ids: [local.id], binding: binding).records.first)
        try repo.modify(id: local.id) { $0.counter = 25 }
        try repo.add(other)
        var remote = local
        remote.secret = Sample.rfcSecret
        remote.modified_date.addTimeInterval(10)
        try peer.saveLocalChanges([row(remote, session: session)])
        let sender = OutgoingAccountChanges(storage: peer)
        let wire = try XCTUnwrap(sender.prepare(ids: [local.id], binding: binding).records.first)
        env.cloud.replacementRows[local.id] = try AccountCloudRecord.decode(wire)
        XCTAssertFalse(try sender.saved(wire))
        let inbox = CloudInbox(storage: first)
        try inbox.receive(modifications: [wire], deletions: [], scope: scope)
        XCTAssertTrue(try outgoing.prepare(ids: [local.id], binding: binding).records.isEmpty)
        try inbox.drain(scope: scope, session: session)
        XCTAssertTrue(try outgoing.saved(early))
        XCTAssertEqual(try inbox.heldPackets(scope: scope).map(\.reason), ["pendingEdit"])

        let reopened = open()
        let queue = OutgoingAccountChanges(storage: reopened)
        let batch = try queue.prepare(ids: [local.id, other.id], binding: binding)
        XCTAssertEqual(batch.remove, [local.id])
        XCTAssertEqual(batch.records.map { $0.recordID.recordName }, [other.id])
        let peerInbox = CloudInbox(storage: peer)
        try peerInbox.receive(modifications: batch.records, deletions: [], scope: scope, session: session)
        XCTAssertFalse(try queue.saved(XCTUnwrap(batch.records.first)))
        XCTAssertNotNil(try peer.account(id: other.id))
        let replay = CloudInbox(storage: reopened)
        let item = try XCTUnwrap(replay.comparisons(scope: scope, session: session).first)
        XCTAssertTrue(item.differentSecrets)
        let client = AccountRepository(storage: reopened)
        client.resume(session)
        let connection = CloudConnection(storage: reopened, cloud: env.cloud)
        env.cloud.error = URLError(.notConnectedToInternet)
        do {
            try await replay.resolve(item, choice: .local, repository: client, connection: connection, cloud: env.cloud)
            XCTFail()
        } catch { }
        env.cloud.error = nil
        XCTAssertTrue(try queue.prepare(ids: [local.id], binding: binding).records.isEmpty)
        try await replay.resolve(item, choice: .local, repository: client, connection: connection, cloud: env.cloud)
        let chosen = try XCTUnwrap(queue.prepare(ids: [local.id], binding: binding).records.first)
        try peerInbox.receive(modifications: [chosen], deletions: [], scope: scope, session: session)
        XCTAssertFalse(try queue.saved(chosen))
        XCTAssertTrue(try replay.heldPackets(scope: scope).isEmpty)
        XCTAssertTrue(try peerInbox.heldPackets(scope: scope).isEmpty)
        let converged = try XCTUnwrap(decrypt(XCTUnwrap(peer.account(id: local.id)), session: session))
        XCTAssertEqual(converged.counter, 25)
        XCTAssertEqual(converged.secret, local.secret)
        XCTAssertEqual(try client.account(id: local.id), converged)
    }

    func testReconnectImportsCleanChangesButPreservesOfflineEditsAndNewRows() async throws {
        let store = env.storage
        let (session, scope) = try bind(store)
        env.cloud.accountID = "test"
        env.cloud.header = session.header
        let clean = Sample.totp()
        let offline = Sample.hotp(counter: 4)
        let added = Sample.totp(name: "only here")
        try store.upsert([row(clean, session: session)])
        try store.saveLocalChanges([row(offline, session: session), row(added, session: session)])
        var newer = clean
        newer.name = "server"
        newer.modified_date.addTimeInterval(10)
        var remote = offline
        remote.name = "changed"
        remote.counter = 20
        remote.modified_date.addTimeInterval(12)
        env.cloud.replacementRows = [clean.id: try row(newer, session: session), offline.id: try row(remote, session: session)]
        let connection = CloudConnection(storage: store, cloud: env.cloud)
        connection.invalidate()
        _ = try await connection.connect(session: session)
        let binding = try XCTUnwrap(store.cloudBinding())
        let inbox = CloudInbox(storage: store)
        XCTAssertEqual(try inbox.blockedIDs(scope: scope), [clean.id, offline.id])
        try inbox.drain(scope: scope, session: session)
        XCTAssertEqual(try decrypt(XCTUnwrap(store.account(id: clean.id)), session: session), newer)
        XCTAssertEqual(try store.account(id: clean.id)?.needsSync, false)
        XCTAssertEqual(try inbox.blockedIDs(scope: scope), [offline.id])
        let repo = AccountRepository(storage: store)
        repo.resume(session)
        let item = try XCTUnwrap(inbox.comparisons(scope: scope, session: session).first)
        try await inbox.resolve(item, choice: .remote, repository: repo, connection: connection, cloud: env.cloud)
        XCTAssertEqual(try repo.account(id: offline.id)?.name, remote.name)
        XCTAssertEqual(try repo.account(id: offline.id)?.counter, 20)
        let batch = try OutgoingAccountChanges(storage: store).prepare(ids: [clean.id, offline.id, added.id], binding: binding)
        XCTAssertEqual(batch.records.map { $0.recordID.recordName }, [added.id])
    }

    func testDeletionRequiresFreshVersionsAndAnOpenSession() async throws {
        let (session, scope) = try bind(env.storage)
        env.cloud.header = session.header
        env.cloud.accountID = "test"
        let connection = CloudConnection(storage: env.storage, cloud: env.cloud)
        let repo = AccountRepository(storage: env.storage)
        repo.resume(session)
        let local = Sample.hotp()
        try repo.add(local)
        let inbox = env.dependencies.sync.inbox
        try inbox.receive(modifications: [], deletions: [(AccountCloudRecord.recordID(local.id), AccountCloudRecord.recordType)],
                          scope: scope, session: session)
        func latest() throws -> CloudConflict { try XCTUnwrap(inbox.comparisons(scope: scope, session: session).first) }
        let deletion = try latest()
        XCTAssertTrue(deletion.involvesDeletion)
        try repo.modify(id: local.id) { $0.counter = 25 }
        do {
            try await inbox.resolve(deletion, choice: .remote, repository: repo, connection: connection, cloud: env.cloud)
            XCTFail()
        } catch AccountEditorError.changed { }
        let updated = try latest()
        var remote = local
        remote.secret = Sample.rfcSecret
        env.cloud.replacementRows[local.id] = try row(remote, session: session)
        do {
            try await inbox.resolve(updated, choice: .remote, repository: repo, connection: connection, cloud: env.cloud)
            XCTFail()
        } catch AccountEditorError.changed { }
        XCTAssertEqual(try repo.account(id: local.id)?.counter, 25)
        let refreshed = try latest()
        XCTAssertTrue(refreshed.differentSecrets)
        repo.close()
        do {
            try await inbox.resolve(refreshed, choice: .remote, repository: repo, connection: connection, cloud: env.cloud)
            XCTFail()
        } catch AccountEditorError.locked { }
        repo.resume(session)
        try await inbox.resolve(refreshed, choice: .remote, repository: repo, connection: connection, cloud: env.cloud)
        XCTAssertEqual(try repo.account(id: local.id)?.counter, 1)
        XCTAssertEqual(try repo.account(id: local.id)?.secret, remote.secret)
        try repo.modify(id: local.id) { $0.name = "mine" }
        env.cloud.replacementRows[local.id] = nil
        try inbox.receive(modifications: [], deletions: [(AccountCloudRecord.recordID(local.id), AccountCloudRecord.recordType)],
                          scope: scope, session: session)
        try await inbox.resolve(try latest(), choice: .remote, repository: repo, connection: connection, cloud: env.cloud)
        XCTAssertTrue(try XCTUnwrap(env.storage.account(id: local.id)).isDeleted)
        XCTAssertTrue(try inbox.blockedIDs(scope: scope).isEmpty)
    }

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
