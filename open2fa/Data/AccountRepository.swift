import Foundation
import RealmSwift

struct CopiedAccount: Sendable {
    var id: String
    var iv: Data
    var payload: Data
    var cipherVersion: Int
}

/// Realm plus the DEK. Heavy decrypt runs off the main actor; the facade stays on it.
@MainActor
final class AccountRepository {
    private let storage: StorageService
    private var crypto: CryptoService?
    private var dek: Data?
    private var legacyKey: Data?
    private var token: NotificationToken?
    private var publishing = false

    private(set) var undecryptableCount = 0
    private(set) var lastAccounts: [AccountData] = []
    private var continuation: AsyncStream<[AccountData]>.Continuation?
    let accounts: AsyncStream<[AccountData]>

    init(storage: StorageService) {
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
        token?.invalidate()
        token = storage.realm?.observe { [weak self] _, _ in
            Task { @MainActor in
                await self?.refresh()
                onChange()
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
        token?.invalidate()
        token = nil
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
        let object = AccountObject(account, cm: crypto)
        guard object.account_data != nil else { throw VaultUnlockError.cryptoFailure }
        try storage.saveOrUpdateAllObjects(objects: [object])
    }

    func update(_ account: AccountData) throws {
        try add(account)
    }

    func delete(id: String) throws {
        try storage.deleteObjectWithId(type: AccountObject.self, id: id)
    }

    func importAll(_ accounts: [AccountData]) throws {
        guard let crypto else { throw VaultUnlockError.cryptoFailure }
        let objects = accounts.map { AccountObject($0, cm: crypto) }
        guard objects.allSatisfy({ $0.account_data != nil }) else { throw VaultUnlockError.cryptoFailure }
        try storage.saveOrUpdateAllObjects(objects: objects)
    }

    func account(id: String) -> AccountData? {
        guard let crypto, let object = storage.account(id: id), !object.isDeleted else { return nil }
        return AccountData(object, cm: crypto)
    }

    /// Every live record. Throws if any ciphertext does not open.
    func liveAccounts() async throws -> [AccountData] {
        let copies = liveCopies()
        guard let dek else { throw VaultUnlockError.cryptoFailure }
        let legacy = legacyKey
        let snapshot = await Task.detached { Self.decrypt(copies, dek: dek, legacy: legacy) }.value
        guard snapshot.failed == 0 else { throw VaultUnlockError.incompleteVault }
        return snapshot.accounts
    }

    private func liveCopies() -> [CopiedAccount] {
        storage.fetch(by: AccountObject.self).compactMap { object in
            guard !object.isDeleted, let payload = object.account_data, !payload.isEmpty else { return nil }
            return CopiedAccount(id: object.id, iv: Data(object.iv), payload: Data(payload), cipherVersion: object.cipherVersion)
        }
    }

    private func upgradeLegacy(_ copies: [CopiedAccount], accounts: [AccountData]) {
        guard let crypto else { return }
        let staleIDs = Set(copies.filter { $0.cipherVersion < KDFParams.current.cipherVersion }.map(\.id))
        guard !staleIDs.isEmpty else { return }
        let updates = accounts.filter { staleIDs.contains($0.id) }.compactMap { account -> AccountBlobUpdate? in
            try? VaultService.reencrypted(account, crypto: crypto)
        }
        guard !updates.isEmpty else { return }
        try? storage.applyUpdates(updates)
    }

    nonisolated private static func decrypt(_ copies: [CopiedAccount], dek: Data, legacy: Data?) -> (accounts: [AccountData], failed: Int) {
        let crypto = CryptoService(key: dek, legacyKey: legacy)
        defer { crypto.wipe() }
        var accounts: [AccountData] = []
        var failed = 0
        for copy in copies {
            if let account = AccountData(copied: copy, cm: crypto) {
                accounts.append(account)
            } else {
                failed += 1
            }
        }
        return (accounts.sorted(), failed)
    }
}

extension AccountData {
    init?(copied: CopiedAccount, cm: CryptoService) {
        guard let decrypted = cm.decrypt(iv: copied.iv, payload: copied.payload, cipherVersion: copied.cipherVersion, aad: Data(copied.id.utf8)),
              let decoded = try? JSONDecoder().decode(AccountData.self, from: decrypted) else { return nil }
        self = decoded
    }
}
