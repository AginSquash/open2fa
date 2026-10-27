import Foundation

/// Realm plus the DEK. Heavy decrypt runs off the main actor; the facade stays on it.
@MainActor
final class AccountRepository {
    private let storage: VaultStore
    private var crypto: CryptoService?
    private var dek: Data?
    private var legacyKey: Data?
    private var observer: NSObjectProtocol?
    private var publishing = false
    private var onChange: (@MainActor () -> Void)?

    private(set) var undecryptableCount = 0
    private(set) var lastAccounts: [AccountData] = []
    private var continuation: AsyncStream<[AccountData]>.Continuation?
    let accounts: AsyncStream<[AccountData]>

    init(storage: VaultStore) {
        self.storage = storage
        var built: AsyncStream<[AccountData]>.Continuation?
        accounts = AsyncStream { built = $0 }
        continuation = built
    }

    func bind(_ session: VaultSession, onChange: @escaping @MainActor () -> Void) {
        crypto?.wipe()
        dek = session.dek
        legacyKey = session.legacyKey
        crypto = CryptoService(key: session.dek, legacyKey: session.legacyKey)
        self.onChange = onChange
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(forName: .vaultStoreDidChange, object: storage, queue: .main) { [weak self] _ in
            Task { @MainActor in
                await self?.refresh()
                self?.onChange?()
            }
        }
    }

    func suspendCrypto() {
        crypto?.wipe()
        crypto = nil
    }

    func resume(_ session: VaultSession) {
        dek = session.dek
        legacyKey = session.legacyKey
        if crypto == nil {
            crypto = CryptoService(key: session.dek, legacyKey: session.legacyKey)
        }
    }

    func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        onChange = nil
        crypto?.wipe()
        crypto = nil
        dek = nil
        legacyKey = nil
        undecryptableCount = 0
        continuation?.finish()
        continuation = nil
    }

    func refresh() async {
        guard !publishing else { return }
        publishing = true
        defer { publishing = false }
        let copies = liveCopies()
        guard let dek else {
            undecryptableCount = 0
            lastAccounts = []
            continuation?.yield([])
            return
        }
        let legacy = legacyKey
        let snapshot = await Task.detached { () -> (accounts: [AccountData], failed: Int) in
            Self.decrypt(copies, dek: dek, legacy: legacy)
        }.value
        undecryptableCount = snapshot.failed
        lastAccounts = snapshot.accounts
        continuation?.yield(snapshot.accounts)
        upgradeLegacy(copies, accounts: snapshot.accounts)
    }

    func add(_ account: AccountData) throws {
        guard let crypto else { throw VaultUnlockError.cryptoFailure }
        let update = try VaultService.reencrypted(account, crypto: crypto)
        let record = AccountRecord(id: update.id, iv: update.iv, accountData: update.accountData,
                                    cipherVersion: update.cipherVersion, isDeleted: false, modifiedAt: Date(), needsSync: true)
        try storage.upsert([record])
        remember(account)
    }

    func update(_ account: AccountData) throws {
        var record = try sealed(account)
        if let existing = storage.account(id: account.id) {
            record.systemFields = existing.systemFields
        }
        try storage.upsert([record])
        remember(account)
    }

    func delete(id: String) throws {
        guard var record = storage.account(id: id) else { return }
        record.accountData = Data()
        record.iv = Data()
        record.isDeleted = true
        record.modifiedAt = Date()
        record.needsSync = true
        try storage.upsert([record])
        lastAccounts.removeAll { $0.id == id }
    }

    func importAll(_ accounts: [AccountData]) throws {
        guard crypto != nil else { throw VaultUnlockError.cryptoFailure }
        let records = try accounts.map { try sealed($0) }
        try storage.upsert(records)
        for account in accounts { remember(account) }
    }

    private func remember(_ account: AccountData) {
        if let index = lastAccounts.firstIndex(where: { $0.id == account.id }) {
            lastAccounts[index] = account
        } else {
            lastAccounts.append(account)
        }
        lastAccounts.sort()
    }

    func account(id: String) -> AccountData? {
        guard let crypto, let record = storage.account(id: id) else { return nil }
        return AccountData(record: record, cm: crypto)
    }

    func liveAccounts() async throws -> [AccountData] {
        let copies = liveCopies()
        guard let dek else { throw VaultUnlockError.cryptoFailure }
        let legacy = legacyKey
        let snapshot = await Task.detached { Self.decrypt(copies, dek: dek, legacy: legacy) }.value
        guard snapshot.failed == 0 else { throw VaultUnlockError.incompleteVault }
        return snapshot.accounts
    }

    private func sealed(_ account: AccountData) throws -> AccountRecord {
        guard let crypto else { throw VaultUnlockError.cryptoFailure }
        let update = try VaultService.reencrypted(account, crypto: crypto)
        return AccountRecord(id: update.id, iv: update.iv, accountData: update.accountData,
                             cipherVersion: update.cipherVersion, isDeleted: false, modifiedAt: Date(), needsSync: true)
    }

    private func liveCopies() -> [AccountRecord] {
        storage.accounts().filter(\.isLive)
    }

    private func upgradeLegacy(_ copies: [AccountRecord], accounts: [AccountData]) {
        guard let crypto else { return }
        let staleIDs = Set(copies.filter { $0.cipherVersion < KDFParams.current.cipherVersion }.map(\.id))
        guard !staleIDs.isEmpty else { return }
        let updates = accounts.filter { staleIDs.contains($0.id) }.compactMap { account -> AccountBlobUpdate? in
            try? VaultService.reencrypted(account, crypto: crypto)
        }
        guard !updates.isEmpty else { return }
        try? storage.applyUpdates(updates)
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
