import CloudKit
import SwiftData
import XCTest
@testable import open2fa

@MainActor
final class CloudInboxTests: AppTestCase {
    func testPostponeIsReversibleAndNewCloudVersionCanRestoreMissingAccount() async throws {
        let (session, scope) = try bind(env.storage)
        env.cloud.header = session.header
        env.cloud.accountID = "test"
        let inbox = env.dependencies.sync.inbox
        let repo = AccountRepository(storage: env.storage)
        repo.resume(session)
        let connection = CloudConnection(storage: env.storage, cloud: env.cloud)
        let account = Sample.totp(name: "recover")
        let verified = try row(account, session: session)
        var damaged = verified
        damaged.accountData = Data(repeating: 1, count: 40)
        env.cloud.replacementRows[account.id] = damaged
        try inbox.receive(modifications: [AccountCloudRecord.makeRecord(damaged)], deletions: [], scope: scope, session: session)
        func review() throws -> CloudConflict { try XCTUnwrap(inbox.comparisons(scope: scope, session: session).first) }
        let item = try review()
        XCTAssertNil(item.repair)
        XCTAssertEqual(item.issue, .cloudCopy)
        XCTAssertNil(item.localDate)
        do {
            try await inbox.resolve(item, choice: .repairFromCloud, repository: repo, connection: connection, cloud: env.cloud)
            XCTFail("Accepted unreadable server data")
        } catch VaultUnlockError.needsRecovery {}
        try inbox.setPostponed(true, item: item, session: session)
        let reopened = CloudInbox(storage: env.storage)
        XCTAssertTrue(try XCTUnwrap(reopened.heldPackets(scope: scope).first).isPostponed)
        XCTAssertEqual(try inbox.blockedIDs(scope: scope), [account.id])
        XCTAssertNil(try env.storage.account(id: account.id))
        XCTAssertEqual(env.cloud.replacementRows[account.id], damaged)
        try inbox.setPostponed(false, item: review(), session: session)
        XCTAssertFalse(try review().isPostponed)
        try inbox.setPostponed(true, item: review(), session: session)
        env.cloud.replacementRows[account.id] = verified
        try await inbox.resolve(review(), choice: .retry, repository: repo, connection: connection, cloud: env.cloud)
        let replacement = try review()
        XCTAssertFalse(replacement.isPostponed)
        XCTAssertEqual(replacement.repair, .repairFromCloud)
        XCTAssertEqual(replacement.versionCount, 2)
        try await inbox.resolve(replacement, choice: .retry, repository: repo, connection: connection, cloud: env.cloud)
        XCTAssertNil(try env.storage.account(id: account.id))
        XCTAssertEqual(try review().versionCount, 2)
        XCTAssertThrowsError(try inbox.setPostponed(true, item: item, session: session))
        try await inbox.resolve(replacement, choice: .repairFromCloud, repository: repo, connection: connection, cloud: env.cloud)
        XCTAssertEqual(try repo.account(id: account.id)?.name, account.name)
        XCTAssertTrue(try inbox.blockedIDs(scope: scope).isEmpty)
    }

    func testRepairOnlyUsesVerifiedSourceAndRechecksBothRevisions() async throws {
        let (session, scope) = try bind(env.storage)
        env.cloud.header = session.header
        env.cloud.accountID = "test"
        let inbox = env.dependencies.sync.inbox
        let repo = AccountRepository(storage: env.storage)
        repo.resume(session)
        let connection = CloudConnection(storage: env.storage, cloud: env.cloud)
        let local = Sample.totp(name: "verified here")
        try repo.add(local)
        var damaged = try row(local, session: session)
        damaged.accountData = Data(repeating: 2, count: 40)
        env.cloud.replacementRows[local.id] = damaged
        try inbox.receive(modifications: [AccountCloudRecord.makeRecord(damaged)], deletions: [], scope: scope, session: session)
        func review() throws -> CloudConflict { try XCTUnwrap(inbox.comparisons(scope: scope, session: session).first) }
        let original = try review()
        XCTAssertEqual(original.repair, .repairFromDevice)
        do {
            try await inbox.resolve(original, choice: .remote, repository: repo, connection: connection, cloud: env.cloud)
            XCTFail("Applied an unreadable copy")
        } catch VaultUnlockError.needsRecovery {}
        try repo.modify(id: local.id) { $0.name = "renamed" }
        do {
            try await inbox.resolve(original, choice: .repairFromDevice, repository: repo, connection: connection, cloud: env.cloud)
            XCTFail("Ignored a local change")
        } catch AccountEditorError.changed {}
        damaged.accountData = Data(repeating: 3, count: 40)
        env.cloud.replacementRows[local.id] = damaged
        do {
            try await inbox.resolve(review(), choice: .repairFromDevice, repository: repo, connection: connection, cloud: env.cloud)
            XCTFail("Ignored a server change")
        } catch AccountEditorError.changed {}
        try await inbox.resolve(review(), choice: .repairFromDevice, repository: repo, connection: connection, cloud: env.cloud)
        XCTAssertEqual(try repo.account(id: local.id)?.name, "renamed")
        XCTAssertTrue(try XCTUnwrap(env.storage.account(id: local.id)).needsSync)
        XCTAssertTrue(try inbox.blockedIDs(scope: scope).isEmpty)

        let server = Sample.totp(name: "verified there")
        let remote = try row(server, session: session)
        var brokenLocal = remote
        brokenLocal.accountData = Data(repeating: 4, count: 40)
        try env.storage.upsert([brokenLocal])
        env.cloud.replacementRows[server.id] = remote
        try inbox.receive(modifications: [AccountCloudRecord.makeRecord(remote)], deletions: [], scope: scope, session: session)
        XCTAssertEqual(try review().repair, .repairFromCloud)
        try await inbox.resolve(review(), choice: .repairFromCloud, repository: repo, connection: connection, cloud: env.cloud)
        XCTAssertEqual(try repo.account(id: server.id)?.name, server.name)
        XCTAssertTrue(try inbox.blockedIDs(scope: scope).isEmpty)
    }

    func testMetadataAndOtherZonesNeverBlockAccountsIncludingPreviouslyStagedInput() throws {
        let store = env.storage
        let (session, scope) = try bind(store)
        let inbox = CloudInbox(storage: store)
        let account = try row(Sample.totp(), session: session)
        let otherZone = CKRecord.ID(recordName: account.id, zoneID: CKRecordZone.ID(zoneName: "Metadata"))
        let records = [
            CKRecord(recordType: VaultHeader.recordType, recordID: AccountCloudRecord.recordID("header")),
            CKRecord(recordType: AccountCloudRecord.recordType, recordID: otherZone),
            CKRecord(recordType: AccountCloudRecord.recordType, recordID: CloudFenceState.recordID)
        ]
        let deletions = records.map { (id: $0.recordID, type: $0.recordType) }
        try inbox.receive(modifications: records, deletions: deletions, scope: scope)
        let context = try store.context()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<StoredCloudPacket>()), 0)

        for (index, record) in records.enumerated() {
            let packet = StoredCloudPacket(scope: scope, id: record.recordID, type: record.recordType,
                                           changeTag: nil, archive: nil, sequence: Int64(index + 1))
            if index != 0 { packet.reviewReason = "wrongTypeOrZone" }
            context.insert(packet)
        }
        try context.save()
        XCTAssertTrue(try inbox.awaitingDecryption(scope: scope).isEmpty)
        XCTAssertTrue(try inbox.blockedIDs(scope: scope).isEmpty)
        XCTAssertTrue(try inbox.heldPackets(scope: scope).isEmpty)
        XCTAssertTrue(try inbox.comparisons(scope: scope, session: session).isEmpty)
        try inbox.receive(modifications: [AccountCloudRecord.makeRecord(account)], deletions: [], scope: scope, session: session)
        XCTAssertEqual(try store.account(id: account.id)?.accountData, account.accountData)
        XCTAssertTrue(try inbox.heldPackets(scope: scope).isEmpty)
    }

    func testUnreadableCopiesKeepTheVerifiedNameAndGroupRevisionsPerAccount() throws {
        let store = env.storage
        let (session, scope) = try bind(store)
        let inbox = CloudInbox(storage: store)
        let local = try row(Sample.totp(name: "local name"), session: session)
        let remote = try row(Sample.totp(name: "remote name"), session: session)
        var damagedDevice = remote
        damagedDevice.accountData = Data(repeating: 1, count: 40)
        try store.upsert([local, damagedDevice])
        var damagedCloud = local
        damagedCloud.accountData = Data(repeating: 2, count: 40)
        let first = AccountCloudRecord.makeRecord(damagedCloud)
        damagedCloud.accountData = Data(repeating: 3, count: 40)
        try inbox.receive(modifications: [first, AccountCloudRecord.makeRecord(damagedCloud), AccountCloudRecord.makeRecord(remote)],
                          deletions: [], scope: scope, session: session)
        let held = try inbox.heldPackets(scope: scope)
        XCTAssertEqual(held.count, 3)
        let items = try inbox.comparisons(scope: scope, session: session)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(Set(items.map(\.reference)).count, 2)
        XCTAssertFalse(items.contains(where: \.canChoose))
        let lhs = try XCTUnwrap(items.first { $0.id == local.id })
        XCTAssertEqual(lhs.issue, .cloudCopy)
        XCTAssertTrue(lhs.localLabel?.contains("local name") == true)
        XCTAssertNil(lhs.remoteLabel)
        let rhs = try XCTUnwrap(items.first { $0.id == remote.id })
        XCTAssertEqual(rhs.issue, .deviceCopy)
        XCTAssertTrue(rhs.remoteLabel?.contains("remote name") == true)
        XCTAssertNil(rhs.localLabel)
        XCTAssertEqual(try store.account(id: local.id)?.accountData, local.accountData)
        XCTAssertEqual(try store.account(id: remote.id)?.accountData, damagedDevice.accountData)
    }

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
