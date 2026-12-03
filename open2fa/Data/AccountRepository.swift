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
    private let afterDecryption: @MainActor () async -> Void

    private(set) var generation = UUID()
    private(set) var undecryptableCount = 0
    private(set) var lastAccounts: [AccountData] = []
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
        observer = NotificationCenter.default.addObserver(forName: .vaultStoreDidChange, object: storage, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let generation = self.generation
                do { try await self.refresh() } catch { return }
                if self.generation == generation, self.activeSession != nil { self.onChange?() }
            }
        }
    }

    func suspendCrypto(retainFor grace: TimeInterval = 0) {
        generation = UUID()
        crypto?.wipe()
        crypto = nil
        lastAccounts.removeAll()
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
        retainedSession = session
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
            await afterDecryption()
            guard self.generation == operation, activeSession != nil else { return nil }
            // An edit may have committed while decryption was running.
            guard storage.accountGeneration == generation else { continue }
            undecryptableCount = snapshot.failed
            lastAccounts = snapshot.accounts
            upgradeLegacy(copies, accounts: snapshot.accounts)
            return snapshot.failed == 0 ? copies : nil
        }
    }

    func add(_ account: AccountData) throws {
        guard let crypto else { throw VaultUnlockError.cryptoFailure }
        let update = try VaultService.reencrypted(account, crypto: crypto)
        let record = AccountRecord(id: update.id, iv: update.iv, accountData: update.accountData,
                                    cipherVersion: update.cipherVersion, isDeleted: false, modifiedAt: Date(), needsSync: true)
        try storage.saveLocalChanges([record])
        remember(account)
    }

    func update(_ account: AccountData) throws {
        try storage.saveLocalChanges([sealed(account)])
        remember(account)
    }

    func delete(id: String) throws {
        guard activeSession != nil else { throw AccountEditorError.locked }
        guard var record = try storage.account(id: id) else { return }
        record.accountData = Data()
        record.iv = Data()
        record.isDeleted = true
        record.modifiedAt = Date()
        record.needsSync = true
        try storage.saveLocalChanges([record])
        lastAccounts.removeAll { $0.id == id }
    }

    func previewImport(_ incoming: [AccountData]) throws -> ImportPreview {
        guard let crypto else { throw AccountEditorError.locked }
        let rows = try storage.accounts()
        let existing = try rows.filter(\.isLive).map { record in
            guard let account = AccountData(record: record, cm: crypto), account.id == record.id else { throw VaultUnlockError.incompleteVault }
            return account
        }
        for item in incoming { try item.validateOTP() }
        let plan = ImportPlan(incoming: incoming, existing: existing, deletedIDs: Set(rows.filter(\.isDeleted).map(\.id)))
        return ImportPreview(plan: plan, baseline: rows)
    }

    func importAll(_ accounts: [AccountData], expectedImportRows: [AccountRecord]? = nil) throws {
        guard crypto != nil else { throw VaultUnlockError.cryptoFailure }
        let records = try accounts.map { try sealed($0) }
        try storage.saveLocalChanges(records, expectedImportRows: expectedImportRows)
        let changed = Set(accounts.map(\.id))
        lastAccounts = (lastAccounts.filter { !changed.contains($0.id) } + accounts).sorted()
    }

    private func remember(_ account: AccountData) {
        if let index = lastAccounts.firstIndex(where: { $0.id == account.id }) {
            lastAccounts[index] = account
        } else {
            lastAccounts.append(account)
        }
        lastAccounts.sort()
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
            guard snapshot.failed == 0 else { throw VaultUnlockError.incompleteVault }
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
        try? storage.applyUpdates(updates, replacing: originals)
    }

    nonisolated private static func decrypt(_ copies: [AccountRecord], dek: Data, legacy: Data?) -> (accounts: [AccountData], failed: Int) {
        let crypto = CryptoService(key: dek, legacyKey: legacy)
        defer { crypto.wipe() }
        var accounts: [AccountData] = []
        var failed = 0
        for copy in copies {
            if let account = AccountData(record: copy, cm: crypto) {
                accounts.append(account)
            } else {
                failed += 1
            }
        }
        return (accounts.sorted(), failed)
    }
}
