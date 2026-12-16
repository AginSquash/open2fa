import Foundation

/// SwiftData plus the DEK. Heavy decrypt runs off the main actor; the facade stays on it.
@MainActor
final class AccountRepository {
    private let onReadFailure: @MainActor () -> Void
    private let storage: VaultStore
    private var crypto: CryptoService?
    private var retainedSession: VaultSession?
    private var expiryTask: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var refreshingGeneration: UUID?
    private var onChange: (@MainActor () -> Void)?
    private let origin = UUID()
    /// Ciphertexts that produced the corresponding entry in lastAccounts. Compare with the
    /// current store row before reusing plaintext, including writes from another store instance.
    private(set) var cachedRows: [String: AccountRecord] = [:]
    private(set) var hasFullSnapshot = false
    private var failedIDs = Set<String>()
    private var changedIDs = Set<String>()
    private var notificationTask: Task<Void, Never>?
    var didDecrypt: ((Int) -> Void)?
    private let afterDecryption: @MainActor () async -> Void

    private(set) var generation = UUID()
    private(set) var undecryptableCount = 0
    private(set) var lastAccounts: [AccountData] = []
    var isBound: Bool { observer != nil }
    var activeSession: VaultSession? { crypto == nil ? nil : retainedSession }

    init(storage: VaultStore, afterDecryption: @escaping @MainActor () async -> Void = {},
         onReadFailure: @escaping @MainActor () -> Void = {}) {
        self.onReadFailure = onReadFailure
        self.storage = storage
        self.afterDecryption = afterDecryption
    }

    /// The repository owns the session shared by the app and its screens. Re-read the current
    /// wrapping before sensitive operations, including from settings opened before a password change.
    func currentSession() throws -> VaultSession {
        guard var session = activeSession else { throw AccountEditorError.locked }
        guard let header = try storage.vaultHeader() else { throw VaultUnlockError.needsRecovery }
        if header != session.header {
            guard header.isAuthentic(dek: session.dek) else { throw VaultUnlockError.needsRecovery }
            try header.validate(dek: session.dek)
            session.header = header
            session.legacyKey = header.unwrapLegacyKey(dek: session.dek)
            resume(session)
        }
        return session
    }

    func check(_ expected: UUID) throws {
        _ = try currentSession()
        guard generation == expected else { throw AccountEditorError.locked }
    }

    func bind(_ session: VaultSession, onChange: @escaping @MainActor () -> Void) {
        resume(session)
        self.onChange = onChange
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(forName: .vaultStoreDidChange, object: storage, queue: .main) { [weak self] note in
            let origin = note.userInfo?[VaultStore.originKey] as? UUID
            let ids = note.userInfo?[VaultStore.changedIDsKey] as? [String]
            MainActor.assumeIsolated {
                guard let self, self.origin != origin, self.activeSession != nil else { return }
                if let ids { self.changedIDs.formUnion(ids) } else { self.hasFullSnapshot = false }
                self.scheduleRefresh()
            }
        }
    }

    private func scheduleRefresh() {
        guard notificationTask == nil else { return }
        let epoch = generation
        notificationTask = Task { [weak self] in
            guard let self, generation == epoch else { return }
            defer { if generation == epoch { notificationTask = nil } }
            do {
                repeat {
                    if !hasFullSnapshot {
                        changedIDs.removeAll()
                        // A full refresh already in flight retries on every intervening commit.
                        guard refreshingGeneration != epoch else { return }
                        try await refresh()
                    } else {
                        let ids = changedIDs
                        changedIDs.removeAll()
                        do { try await refresh(ids: ids, epoch: epoch) }
                        catch { onReadFailure(); throw error }
                    }
                    guard generation == epoch, activeSession != nil else { return }
                } while !changedIDs.isEmpty || !hasFullSnapshot
                onChange?()
            } catch { return }
        }
    }

    private func refresh(ids: Set<String>, epoch: UUID) async throws {
        guard !ids.isEmpty, let session = activeSession else { return }
        let version = storage.accountGeneration
        let copies = try storage.accounts(ids: ids).filter(\.isLive)
        let snapshot = await Task.detached { Self.decrypt(copies, dek: session.dek, legacy: session.legacyKey) }.value
        didDecrypt?(copies.count)
        await afterDecryption()
        guard generation == epoch, activeSession != nil else { return }
        guard storage.accountGeneration == version else { changedIDs.formUnion(ids); return }
        for id in ids { cachedRows[id] = nil }
        for row in copies { cachedRows[row.id] = row }
        merge(snapshot.accounts, replacing: ids)
        failedIDs.formUnion(snapshot.failed)
        undecryptableCount = failedIDs.count
        upgradeLegacy(copies, accounts: snapshot.accounts)
    }

    func suspendCrypto(retainFor grace: TimeInterval = 0) {
        generation = UUID()
        notificationTask?.cancel()
        notificationTask = nil
        changedIDs.removeAll()
        failedIDs.removeAll()
        hasFullSnapshot = false
        crypto?.wipe()
        crypto = nil
        lastAccounts.removeAll()
        cachedRows.removeAll()
        undecryptableCount = 0
        expiryTask?.cancel()
        expiryTask = nil
        guard grace.isFinite, grace > 0 else { retainedSession = nil; return }
        let suspended = generation
        expiryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(grace)) } catch { return }
            if self?.generation == suspended { self?.retainedSession = nil }
        }
    }

    @discardableResult
    func restoreAfterGrace() -> Bool {
        guard let retainedSession else { return false }
        if crypto == nil { resume(retainedSession) }
        return true
    }

    func resume(_ session: VaultSession) {
        if let activeSession, activeSession.header == session.header,
           activeSession.dek == session.dek, activeSession.legacyKey == session.legacyKey { return }
        expiryTask?.cancel()
        expiryTask = nil
        generation = UUID()
        notificationTask?.cancel()
        notificationTask = nil
        hasFullSnapshot = false
        retainedSession = session
        cachedRows.removeAll()
        crypto?.wipe()
        crypto = CryptoService(key: session.dek, legacyKey: session.legacyKey)
    }

    func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        onChange = nil
        suspendCrypto()
    }

    /// Only a complete, decrypted snapshot can authorize cleanup of the legacy file.
    @discardableResult
    func refresh() async throws -> [AccountRecord]? {
        let operation = generation
        guard refreshingGeneration != operation, let session = activeSession else { return nil }
        refreshingGeneration = operation
        defer { if refreshingGeneration == operation { refreshingGeneration = nil } }
        let dek = session.dek
        let legacy = session.legacyKey
        while true {
            let generation = storage.accountGeneration
            let copies: [AccountRecord]
            do {
                copies = try liveCopies()
            } catch {
                onReadFailure()
                throw error
            }
            let snapshot = await Task.detached {
                Self.decrypt(copies, dek: dek, legacy: legacy)
            }.value
            didDecrypt?(copies.count)
            await afterDecryption()
            guard self.generation == operation, activeSession != nil else { return nil }
            // An edit may have committed while decryption was running.
            guard storage.accountGeneration == generation else { continue }
            hasFullSnapshot = true
            failedIDs = snapshot.failed
            undecryptableCount = failedIDs.count
            lastAccounts = snapshot.accounts
            cachedRows = Dictionary(uniqueKeysWithValues: copies.map { ($0.id, $0) })
            upgradeLegacy(copies, accounts: snapshot.accounts)
            return snapshot.failed.isEmpty ? copies : nil
        }
    }

    func add(_ account: AccountData) throws {
        try importAll([account])
    }

    /// The form retains its original ciphertext even when another device refreshes the list.
    func update(_ account: AccountData, replacing original: AccountRecord? = nil) throws {
        guard crypto != nil else { throw VaultUnlockError.cryptoFailure }
        guard let before = original ?? cachedRows[account.id], before.id == account.id else {
            throw AccountEditorError.notFound
        }
        try importAll([account], originals: [account.id: before])
    }

    private func decoded(_ row: AccountRecord, using cached: [String: AccountData]) throws -> AccountData {
        guard let crypto else { throw AccountEditorError.locked }
        if let copy = cachedRows[row.id], LegacyVaultSnapshot.matches(copy, row), let account = cached[row.id] {
            return account
        }
        didDecrypt?(1)
        guard row.isLive, let account = AccountData(record: row, cm: crypto), account.id == row.id else {
            throw VaultUnlockError.incompleteVault
        }
        return account
    }

    func modify(id: String, _ apply: (inout AccountData) throws -> Void) throws {
        guard let row = try storage.account(id: id), row.isLive else { throw AccountEditorError.notFound }
        let cached = lastAccounts.first { $0.id == id }.map { [id: $0] } ?? [:]
        var account = try decoded(row, using: cached)
        try apply(&account)
        account.modified_date = Date()
        try account.validateOTP()
        try update(account, replacing: row)
    }

    func reorder(_ ids: [String]) throws {
        let rows = try liveCopies()
        guard rows.count == ids.count, Set(ids) == Set(rows.map(\.id)) else {
            hasFullSnapshot = false
            scheduleRefresh()
            throw AccountEditorError.changed
        }
        let before = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        let cached = Dictionary(uniqueKeysWithValues: lastAccounts.map { ($0.id, $0) })
        let now = Date()
        var changes: [AccountData] = []
        for (index, id) in ids.enumerated() {
            guard let row = before[id] else { throw AccountEditorError.changed }
            var account = try decoded(row, using: cached)
            if account.sortOrder == index { continue }
            account.sortOrder = index
            account.modified_date = now
            changes.append(account)
        }
        try importAll(changes, originals: before)
    }

    func delete(id: String, replacing original: AccountRecord? = nil) throws {
        guard activeSession != nil else { throw AccountEditorError.locked }
        guard let before = original ?? cachedRows[id] else {
            if try storage.account(id: id) == nil { return }
            throw AccountEditorError.notFound
        }
        guard before.id == id else { throw AccountEditorError.changed }
        let tombstone = AccountRecord(id: id, iv: Data(), accountData: Data(),
                                      cipherVersion: before.cipherVersion, isDeleted: true, modifiedAt: Date())
        try storage.saveLocalChanges([tombstone], checking: [id: before], origin: origin)
        cachedRows[id] = nil
        merge([], replacing: [id])
    }

    func previewImport(_ incoming: [AccountData]) throws -> ImportPreview {
        guard crypto != nil else { throw AccountEditorError.locked }
        let rows = try storage.accounts()
        let plaintexts = Dictionary(uniqueKeysWithValues: lastAccounts.map { ($0.id, $0) })
        let existing = try rows.filter(\.isLive).map { try decoded($0, using: plaintexts) }
        for item in incoming { try item.validateOTP() }
        let plan = ImportPlan(incoming: incoming, existing: existing, deletedIDs: Set(rows.filter(\.isDeleted).map(\.id)))
        return ImportPreview(plan: plan, baseline: rows)
    }

    func commitImport(_ preview: ImportPreview, confirmedUpdates: Set<String>) throws {
        let preview = try preview.validated(confirmedUpdates)
        let updates = preview.plan.accepted
        try importAll(preview.added + updates, expectedImportRows: preview.baseline)
        if !preview.added.isEmpty || !updates.isEmpty { onChange?() }
    }

    func importAll(_ accounts: [AccountData], expectedImportRows: [AccountRecord]? = nil,
                   originals: [String: AccountRecord] = [:]) throws {
        guard crypto != nil else { throw VaultUnlockError.cryptoFailure }
        let records = try accounts.map { try sealed($0) }
        try storage.saveLocalChanges(records, expectedImportRows: expectedImportRows,
                                     checking: expectedImportRows == nil ? originals : nil, origin: origin)
        for row in records { cachedRows[row.id] = row }
        merge(accounts, replacing: Set(accounts.map(\.id)))
    }

    /// The caller already has these plaintexts. Replace the affected IDs and sort once.
    private func merge(_ accounts: [AccountData], replacing ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var batch: [String: AccountData] = [:]
        for account in accounts { batch[account.id] = account }
        lastAccounts.removeAll { ids.contains($0.id) }
        lastAccounts.append(contentsOf: batch.values)
        lastAccounts.sort()
        failedIDs.subtract(ids)
        undecryptableCount = failedIDs.count
    }

    func account(id: String) throws -> AccountData? {
        guard let crypto, let record = try storage.account(id: id) else { return nil }
        return AccountData(record: record, cm: crypto)
    }

    func liveAccounts() async throws -> [AccountData] {
        guard activeSession != nil else { throw VaultUnlockError.cryptoFailure }
        let session = try currentSession()
        let operation = generation
        while true {
            let version = storage.accountGeneration
            let copies = try liveCopies()
            let snapshot = await Task.detached { Self.decrypt(copies, dek: session.dek, legacy: session.legacyKey) }.value
            await afterDecryption()
            try check(operation)
            guard version == storage.accountGeneration else { continue }
            guard snapshot.failed.isEmpty else { throw VaultUnlockError.incompleteVault }
            return snapshot.accounts
        }
    }

    private func sealed(_ account: AccountData) throws -> AccountRecord {
        guard let crypto else { throw VaultUnlockError.cryptoFailure }
        let update = try VaultService.reencrypted(account, crypto: crypto)
        return AccountRecord(id: update.id, iv: update.iv, accountData: update.accountData,
                             cipherVersion: update.cipherVersion, isDeleted: false, modifiedAt: Date(), needsSync: true)
    }

    private func liveCopies() throws -> [AccountRecord] {
        try storage.accounts().filter(\.isLive)
    }

    private func upgradeLegacy(_ copies: [AccountRecord], accounts: [AccountData]) {
        guard let crypto else { return }
        let staleIDs = Set(copies.filter { $0.cipherVersion < KDFParams.current.cipherVersion }.map(\.id))
        guard !staleIDs.isEmpty else { return }
        let updates = accounts.filter { staleIDs.contains($0.id) }.compactMap { account -> AccountBlobUpdate? in
            try? VaultService.reencrypted(account, crypto: crypto)
        }
        guard !updates.isEmpty else { return }
        let originals = Dictionary(uniqueKeysWithValues: copies.filter { staleIDs.contains($0.id) }.map { ($0.id, $0) })
        do {
            try storage.applyUpdates(updates, replacing: originals, origin: origin)
            for update in updates {
                guard let row = try storage.account(id: update.id),
                      row.iv == update.iv, row.accountData == update.accountData else { continue }
                cachedRows[row.id] = row
            }
        } catch { /* A later refresh will retry this optional upgrade. */ }
    }

    nonisolated private static func decrypt(_ copies: [AccountRecord], dek: Data, legacy: Data?) -> (accounts: [AccountData], failed: Set<String>) {
        let crypto = CryptoService(key: dek, legacyKey: legacy)
        defer { crypto.wipe() }
        var accounts: [AccountData] = []
        var failed = Set<String>()
        for copy in copies {
            if let account = AccountData(record: copy, cm: crypto), account.id == copy.id {
                accounts.append(account)
            } else {
                failed.insert(copy.id)
            }
        }
        return (accounts.sorted(), failed)
    }
}
