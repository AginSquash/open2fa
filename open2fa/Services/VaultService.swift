import Foundation
import LocalAuthentication

struct AccountBlobUpdate: Sendable {
    let id: String
    let iv: Data
    let accountData: Data
    let cipherVersion: Int
}

struct VaultSession {
    var dek: Data
    /// v1 key, to read v1 records still arriving from old clients.
    var legacyKey: Data?
    var header: VaultHeader
}

struct VaultOpenResult {
    enum QuickUnlock {
        case unchanged, disabled, enabled, unavailable

        var warning: String? {
            guard self == .unavailable else { return nil }
            return L10n.Vault.biometricSetupFailed
        }
    }

    let session: VaultSession
    let quickUnlock: QuickUnlock
}

enum VaultState {
    case uninitialized
    case needsRecovery
    case keychainUnavailable(KeychainOperationError)
    case v1
    case v2(VaultHeader)
}

@MainActor
final class VaultService {
    nonisolated static let iterations = BackupWriter.iterations
    nonisolated static let backupAAD = BackupWriter.backupAAD

    let keychain: KeychainService
    let storage: VaultStore
    var preferences: UserDefaultsService { storage.preferences }
    private var startupKeychainError: KeychainOperationError?
    private let cloud: any CloudGateway
    private let biometrics: any BiometricAuthenticating
    private let cloudEnabled: () -> Bool
    private var changingPassword = false
    /// Best-effort removal of v1 iCloud records after unlock. Exposed so tests can await it.
    private(set) var legacyCleanupTask: Task<Void, Never>?

    init(keychain: KeychainService, storage: VaultStore, cloud: any CloudGateway, biometrics: any BiometricAuthenticating, cloudEnabled: @escaping () -> Bool) {
        self.keychain = keychain
        self.storage = storage
        self.cloud = cloud
        self.biometrics = biometrics
        self.cloudEnabled = cloudEnabled
    }

    enum StartupAction { case startSync, resumeReplacement }

    func prepareStartup() -> StartupAction? {
        startupKeychainError = nil
        let inspection = inspectStartup()
        switch inspection.state {
        case .uninitialized:
            // A reinstall may leave biometric or incomplete legacy items in Keychain.
            do { try keychain.reset() }
            catch { startupKeychainError = error as? KeychainOperationError ?? .remove(error); return nil }
        case .v2: preferences.set(true, forKey: .alreadyInited)
        case .v1:
            // Keychain survives an uninstall. v1 also cleared it on the first run after a reinstall.
            guard hasOnlyLegacyLeftovers else { break }
            do { try keychain.reset() }
            catch { startupKeychainError = error as? KeychainOperationError ?? .remove(error); return nil }
        case .needsRecovery, .keychainUnavailable: return nil
        }
        return inspection.action
    }

    func state() -> VaultState { inspectStartup().state }

    /// v1 set `alreadyInited` before creating or restoring a vault, so its absence with an empty store means a new installation.
    private var hasOnlyLegacyLeftovers: Bool {
        !preferences.get(key: .alreadyInited) && (try? storage.containsAccounts()) == false
    }

    private func inspectStartup() -> (state: VaultState, action: StartupAction?) {
        if let startupKeychainError { return (.keychainUnavailable(startupKeychainError), nil) }
        do {
            let header = try storage.startupHeader()
            let action: StartupAction = try storage.cloudReplacement() == nil ? .startSync : .resumeReplacement
            let occupied = try storage.containsAccounts()
            if let header { return (.v2(header), action) }
            if try keychain.hasV1Vault { return (.v1, action) }
            if occupied || preferences.get(key: .alreadyInited) { return (.needsRecovery, nil) }
            return (.uninitialized, action)
        } catch let error as KeychainOperationError {
            return (.keychainUnavailable(error), nil)
        } catch {
            return (.needsRecovery, nil)
        }
    }

    func unlock(password: String, saveKey: Bool, enforcePolicy: Bool, restoringLegacyAccount: String? = nil) async throws -> VaultSession {
        try await openWithPassword(password: password, saveKey: saveKey, enforcePolicy: enforcePolicy,
                                   restoringLegacyAccount: restoringLegacyAccount).session
    }

    /// `withoutCloud` upgrades a synced v1 vault on this device only. Use it after the user accepts that choice.
    func openWithPassword(password: String, saveKey: Bool, enforcePolicy: Bool,
                          restoringLegacyAccount: String? = nil, withoutCloud: Bool = false) async throws -> VaultOpenResult {
        let localState = state()
        if case .keychainUnavailable(let error) = localState { throw error }
        if case .needsRecovery = localState { throw VaultUnlockError.needsRecovery }
        if enforcePolicy, let reason = PasswordPolicy.rejectionReason(password) {
            throw VaultUnlockError.weakPassword(reason)
        }
        switch localState {
        case .keychainUnavailable(let error): throw error
        case .needsRecovery:
            throw VaultUnlockError.needsRecovery
        case .v2(let header):
            let effective = try await recoverPasswordChange(password: password, local: header)
            let session = try await unlockV2(password: password, header: effective)
            // Retry an interrupted legacy cleanup after a verified v2 unlock.
            if session.legacyKey != nil, try keychain.hasV1Vault { try keychain.removeV1Items() }
            maintainCloudHeader(for: session)
            guard saveKey, preferences.get(key: .storageLocalKeychainEnable),
                  !preferences.get(key: .biometricKeyStored) else {
                return VaultOpenResult(session: session, quickUnlock: .unchanged)
            }
            return configureQuickUnlock(for: session, requested: true)
        case .v1:
            let session = try await migrateV1(password: password, saveKey: saveKey,
                                              restoringLegacyAccount: restoringLegacyAccount, withoutCloud: withoutCloud)
            if !withoutCloud { maintainCloudHeader(for: session) }
            return configureQuickUnlock(for: session, requested: saveKey)
        case .uninitialized:
            let created = try await create(password: password)
            return configureQuickUnlock(for: created, requested: saveKey)
        }
    }

    func unlockWithBiometrics() async throws -> VaultSession {
        switch state() {
        case .needsRecovery: throw VaultUnlockError.needsRecovery
        case .keychainUnavailable(let error): throw error
        default: break
        }
        let context = try await biometrics.authenticatedContext()
        var session = try session(using: context)
        if let change = try storage.pendingPasswordChange(), !changingPassword, cloudEnabled() {
            session.header = try await Self.reconcile(change, dek: session.dek, storage: storage, cloud: cloud) { self.cloudEnabled() }
        }
        maintainCloudHeader(for: session)
        return session
    }

    func session(using context: LAContext) throws -> VaultSession {
        let header: VaultHeader
        switch state() {
        case .v2(let stored): header = stored
        case .keychainUnavailable(let error): throw error
        case .v1: throw VaultUnlockError.needsPassword
        case .needsRecovery, .uninitialized: throw VaultUnlockError.needsRecovery
        }
        guard let dek = try keychain.getKey(context: context) else { throw VaultUnlockError.keyNotSaved }
        guard header.dekMatches(dek) else {
            try keychain.removeKey()
            throw VaultUnlockError.wrongPassword
        }
        try header.validate(dek: dek)
        return VaultSession(dek: dek, legacyKey: header.unwrapLegacyKey(dek: dek), header: header)
    }

    /// Called only after the vault header and any initial accounts have been committed.
    func configureQuickUnlock(for session: VaultSession, requested: Bool) -> VaultOpenResult {
        let outcome: VaultOpenResult.QuickUnlock
        if requested {
            do {
                try keychain.setKey(session.dek)
                outcome = .enabled
            } catch {
                outcome = .unavailable
            }
        } else {
            outcome = .disabled
        }
        preferences.set(outcome == .enabled, forKey: .storageLocalKeychainEnable)
        return VaultOpenResult(session: session, quickUnlock: outcome)
    }

    func createForImport(password: String, saveKey: Bool, accounts: [AccountData]) async throws -> VaultOpenResult {
        if let reason = PasswordPolicy.rejectionReason(password) { throw VaultUnlockError.weakPassword(reason) }
        let session = try await create(password: password, importing: accounts)
        return configureQuickUnlock(for: session, requested: saveKey)
    }

    private func create(password: String, importing accounts: [AccountData]? = nil) async throws -> VaultSession {
        let salt = try CryptoService.randomBytes(16)
        let kek = try await CryptoService.deriveKey(password: password, salt: salt, iterations: Self.iterations)
        let dek = try CryptoService.randomBytes(32)
        var header = VaultHeader(
            iterations: Self.iterations,
            salt: salt,
            wrappedDEK: try VaultHeader.makeWrappedDEK(dek, kek: kek),
            legacyWrapped: nil,
            dekCheck: try VaultHeader.makeCheck(dek: dek)
        )
        header.authenticate(dek: dek)
        guard case .uninitialized = state() else { throw VaultUnlockError.needsRecovery }
        if let accounts {
            let crypto = CryptoService(key: dek)
            defer { crypto.wipe() }
            let records = try accounts.map { account in
                let blob = try Self.reencrypted(account, crypto: crypto)
                return AccountRecord(id: blob.id, iv: blob.iv, accountData: blob.accountData,
                                     cipherVersion: blob.cipherVersion, isDeleted: false, modifiedAt: Date(), needsSync: true)
            }
            try storage.saveLocalChanges(records, expectedImportRows: [], creating: header)
        } else {
            try storage.saveVaultHeader(header)
        }
        preferences.set(true, forKey: .alreadyInited)
        return VaultSession(dek: dek, legacyKey: nil, header: header)
    }

    private func unlockV2(password: String, header local: VaultHeader) async throws -> VaultSession {
        var opened = local
        let binding = try storage.cloudBinding()
        var sourceAccount: String?
        let kek = try await CryptoService.deriveKey(password: password, salt: local.salt, iterations: local.iterations)
        let dek: Data
        if let key = local.unwrapDEK(kek: kek) {
            dek = key
        } else {
            guard cloudEnabled(), let account = try? await cloud.accountIdentifier(),
                  await mayReadCloud(account: account, binding: binding),
                  let remote = try? await cloud.fetchVaultHeader(),
                  remote.isSupported, remote.revision > local.revision else { throw VaultUnlockError.wrongPassword }
            sourceAccount = account
            let remoteKEK = try await CryptoService.deriveKey(password: password, salt: remote.salt, iterations: remote.iterations)
            guard let key = remote.unwrapDEK(kek: remoteKEK), local.dekMatches(key) else {
                throw VaultUnlockError.wrongPassword
            }
            try local.validate(dek: key)
            // Older clients change only the password wrapping and revision. Preserve the recovery key.
            if remote.authenticator == nil {
                guard remote.legacyWrapped == local.legacyWrapped, remote.formatVersion == local.formatVersion,
                      remote.minReaderVersion == local.minReaderVersion else { throw VaultUnlockError.needsRecovery }
            }
            opened = remote
            dek = key
        }
        try opened.validate(dek: dek)
        if opened.authenticator == nil { opened.authenticate(dek: dek) }
        guard case .v2(let current) = state() else { throw VaultUnlockError.needsRecovery }
        guard current == local else { throw VaultUnlockError.headerConflict }
        if let sourceAccount {
            guard await mayReadCloud(account: sourceAccount, binding: binding) else { throw VaultUnlockError.headerConflict }
            try acceptCloudHeader(opened, replacing: local, account: sourceAccount, binding: binding, dek: dek)
        } else if opened != local {
            try storage.saveVaultHeader(opened, replacing: local)
        }
        return VaultSession(dek: dek, legacyKey: opened.unwrapLegacyKey(dek: dek), header: opened)
    }

    private func migrateV1(password: String, saveKey: Bool, restoringLegacyAccount: String?, withoutCloud: Bool) async throws -> VaultSession {
        let params = try keychain.loadParams()
        guard params == .legacy,
              let saltString = try keychain.getSalt(),
              let v1Salt = CryptoService.saltData(stored: saltString, isBase64: false),
              let iv = try keychain.getIV_KVC(),
              let kvc = try keychain.getKVC() else {
            throw VaultUnlockError.needsRecovery
        }
        var v1Key = try await CryptoService.deriveKey(password: password, salt: v1Salt, iterations: params.iterations)
        let v1Crypto = CryptoService(legacyKey: v1Key)
        defer { v1Crypto.wipe() }
        if !v1Crypto.openKVC(iv: iv, kvc: kvc) {
            guard restoringLegacyAccount == nil, !withoutCloud,
                  let shared = await sharedLegacyKey(password: password, iv: iv, kvc: kvc) else { throw VaultUnlockError.wrongPassword }
            v1Key = shared
        }

        let salt = try CryptoService.randomBytes(16)
        let kek = try await CryptoService.deriveKey(password: password, salt: salt, iterations: Self.iterations)
        var dek = try CryptoService.randomBytes(32)
        var header = VaultHeader(
            iterations: Self.iterations,
            salt: salt,
            wrappedDEK: try VaultHeader.makeWrappedDEK(dek, kek: kek),
            legacyWrapped: try VaultHeader.makeLegacyWrapped(v1Key, dek: dek),
            dekCheck: try VaultHeader.makeCheck(dek: dek)
        )
        header.authenticate(dek: dek)

        if restoringLegacyAccount != nil || (cloudEnabled() && !withoutCloud) {
            do {
                (header, dek) = try await shareUpgrade(header, dek: dek, v1Key: v1Key, password: password,
                                                       restoringLegacyAccount: restoringLegacyAccount)
            } catch where restoringLegacyAccount == nil {
                throw VaultUnlockError.cloudUpgrade(CloudUpgradeProblem(error))
            }
        }

        let crypto = CryptoService(key: dek, legacyKey: v1Key)
        defer { crypto.wipe() }
        let live = try storage.accounts().filter(\.isLive)
        var updates: [AccountBlobUpdate] = []
        for record in live {
            guard let account = AccountData(record: record, cm: crypto) else {
                // v1 skipped damaged rows. Keep them unchanged and let the list report them, so
                // they do not lock the readable accounts. A v2 row means its header is missing.
                guard record.cipherVersion == KDFParams.legacy.cipherVersion else { throw VaultUnlockError.incompleteVault }
                continue
            }
            if record.cipherVersion >= KDFParams.current.cipherVersion { continue }
            updates.append(try Self.reencrypted(account, crypto: crypto))
        }
        try storage.commitMigration(updates: updates, header: header)
        try keychain.removeV1Items()
        if !saveKey { try keychain.removeKey() }
        return VaultSession(dek: dek, legacyKey: v1Key, header: header)
    }

    /// Claims the iCloud header for this upgrade, or adopts the key of the device that claimed it first.
    private func shareUpgrade(_ proposed: VaultHeader, dek: Data, v1Key: Data, password: String,
                              restoringLegacyAccount: String?) async throws -> (VaultHeader, Data) {
        let v1Crypto = CryptoService(legacyKey: v1Key)
        defer { v1Crypto.wipe() }
        let account: String
        let winner: VaultHeader
        do {
            account = try await cloud.accountIdentifier()
            guard restoringLegacyAccount == nil || restoringLegacyAccount == account else { throw VaultUnlockError.headerConflict }
            if try await cloud.fetchVaultHeader() == nil {
                let metadata = try await cloud.fetchPublicEncryptData()
                guard metadata.isEmpty || metadata.contains(where: { $0.canRecover(with: v1Crypto) }) else {
                    throw VaultUnlockError.headerConflict
                }
            }
            guard try await cloud.accountIdentifier() == account else { throw VaultUnlockError.headerConflict }
            winner = try await cloud.claimVaultHeader(proposed)
            guard try await cloud.accountIdentifier() == account else { throw VaultUnlockError.headerConflict }
        } catch let error as VaultUnlockError {
            throw error
        } catch {
            throw VaultUnlockError.cloudUnavailable
        }
        guard winner != proposed else { return (proposed, dek) }

        guard winner.isSupported, winner.formatVersion == VaultHeader.currentFormat,
              winner.minReaderVersion > 0 else { throw VaultUnlockError.needsRecovery }
        let remoteKEK = try await CryptoService.deriveKey(password: password, salt: winner.salt, iterations: winner.iterations)
        guard let remoteDEK = winner.unwrapDEK(kek: remoteKEK), winner.dekMatches(remoteDEK) else {
            // Without a wrapped v1 key the winner was not upgraded from this vault, so no new password can open both.
            throw winner.legacyWrapped == nil && restoringLegacyAccount == nil ? VaultUnlockError.headerConflict : .wrongPassword
        }
        try winner.validate(dek: remoteDEK)
        var header = winner
        if winner.legacyWrapped == nil {
            guard header.revision < Int.max else { throw VaultUnlockError.needsRecovery }
            header.legacyWrapped = try VaultHeader.makeLegacyWrapped(v1Key, dek: remoteDEK)
            header.revision += 1
            header.authenticate(dek: remoteDEK)
            guard try await cloud.accountIdentifier() == account else { throw VaultUnlockError.headerConflict }
            try await cloud.pushVaultHeader(header, replacing: winner, binding: nil)
        } else {
            guard winner.unwrapLegacyKey(dek: remoteDEK) == v1Key else { throw VaultUnlockError.needsRecovery }
            if header.authenticator == nil { header.authenticate(dek: remoteDEK) }
        }
        guard try await cloud.accountIdentifier() == account else { throw VaultUnlockError.headerConflict }
        return (header, remoteDEK)
    }

    /// Another device may have upgraded the vault and changed its password. The new password then opens
    /// the iCloud header, which carries the v1 key. The local verifier proves that this is the same vault.
    private func sharedLegacyKey(password: String, iv: [UInt8], kvc: Data) async -> Data? {
        guard cloudEnabled(), let account = try? await cloud.accountIdentifier(),
              await mayReadCloud(account: account, binding: nil),
              let remote = try? await cloud.fetchVaultHeader(),
              remote.isSupported, remote.formatVersion == VaultHeader.currentFormat, remote.legacyWrapped != nil,
              let kek = try? await CryptoService.deriveKey(password: password, salt: remote.salt, iterations: remote.iterations),
              let dek = remote.unwrapDEK(kek: kek), (try? remote.validate(dek: dek)) != nil,
              let key = remote.unwrapLegacyKey(dek: dek) else { return nil }
        let crypto = CryptoService(legacyKey: key)
        defer { crypto.wipe() }
        return crypto.openKVC(iv: iv, kvc: kvc) ? key : nil
    }

    static func reencrypted(_ account: AccountData, crypto: CryptoService) throws -> AccountBlobUpdate {
        let encoded = try JSONEncoder().encode(account)
        let sealed = try crypto.encrypt(plaintext: encoded, aad: Data(account.id.utf8))
        return AccountBlobUpdate(id: account.id, iv: sealed.iv, accountData: sealed.ciphertext, cipherVersion: KDFParams.current.cipherVersion)
    }

    func verifyPassword(_ password: String, session: VaultSession) async -> Bool {
        guard let kek = try? await CryptoService.deriveKey(password: password, salt: session.header.salt, iterations: session.header.iterations),
              let dek = session.header.unwrapDEK(kek: kek) else { return false }
        return CryptoService.constantTimeEqual(dek, session.dek)
    }

    func changePassword(current: String, newPassword: String, session: VaultSession,
                        isCurrent: @MainActor () -> Bool = { true }) async throws -> VaultSession {
        guard try storage.cloudReplacement() == nil else { throw VaultUnlockError.headerConflict }
        guard !changingPassword, try storage.pendingPasswordChange() == nil else { throw VaultUnlockError.passwordChangePending }
        changingPassword = true
        defer { changingPassword = false }
        if let reason = PasswordPolicy.rejectionReason(newPassword) {
            throw VaultUnlockError.weakPassword(reason)
        }
        guard await verifyPassword(current, session: session) else { throw VaultUnlockError.wrongPassword }

        guard isCurrent() else { throw AccountEditorError.locked }
        try session.header.validate(dek: session.dek)
        guard session.header.revision < Int.max else { throw VaultUnlockError.needsRecovery }
        var header = session.header
        let salt = try CryptoService.randomBytes(16)
        let kek = try await CryptoService.deriveKey(password: newPassword, salt: salt, iterations: Self.iterations)
        header.salt = salt
        header.iterations = Self.iterations
        header.wrappedDEK = try VaultHeader.makeWrappedDEK(session.dek, kek: kek)
        header.revision += 1
        header.authenticate(dek: session.dek)

        if cloudEnabled() {
            let accountID: String
            do {
                accountID = try await cloud.accountIdentifier()
            } catch {
                throw VaultUnlockError.cloudUnavailable
            }
            guard let binding = try storage.cloudBinding(),
                  try CloudBinding(accountID: accountID, dek: session.dek, header: session.header, generation: binding.generation) == binding
            else { throw VaultUnlockError.headerConflict }
            let updatedBinding = try CloudBinding(accountID: accountID, dek: session.dek, header: header, generation: binding.generation)
            let change = PendingPasswordChange(previous: session.header, proposed: header, binding: binding, updatedBinding: updatedBinding)
            do {
                guard try await cloud.activeGeneration(account: accountID, vaultID: binding.vaultID) == binding.generation,
                      try await cloud.fetchVaultHeader() == change.previous,
                      try await cloud.accountIdentifier() == accountID else { throw VaultUnlockError.headerConflict }
            } catch let error as VaultUnlockError {
                throw error
            } catch {
                throw VaultUnlockError.cloudUnavailable
            }
            guard isCurrent() else { throw AccountEditorError.locked }
            try storage.beginPasswordChange(change)
            do {
                try await cloud.pushVaultHeader(header, replacing: change.previous, binding: binding)
            } catch VaultUnlockError.headerConflict {
                try storage.resolvePasswordChange(change, committed: false)
                throw VaultUnlockError.headerConflict
            } catch {
                // A failed response may follow a successful server write.
                throw VaultUnlockError.passwordChangePending
            }
            do {
                guard try await cloud.accountIdentifier() == accountID else { throw VaultUnlockError.passwordChangePending }
                guard isCurrent() else { throw VaultUnlockError.passwordChangePending }
                try storage.resolvePasswordChange(change, committed: true)
            } catch {
                throw VaultUnlockError.passwordChangePending
            }
        } else {
            guard isCurrent() else { throw AccountEditorError.locked }
            try storage.saveVaultHeader(header, replacing: session.header)
        }
        var updated = session
        updated.header = header
        return updated
    }

    private func recoverPasswordChange(password: String, local: VaultHeader) async throws -> VaultHeader {
        guard cloudEnabled(), !changingPassword, let change = try storage.pendingPasswordChange() else { return local }
        guard change.previous == local else { throw VaultUnlockError.needsRecovery }
        for header in [local, change.proposed] {
            guard header.isSupported else { throw VaultUnlockError.needsRecovery }
            let kek = try await CryptoService.deriveKey(password: password, salt: header.salt, iterations: header.iterations)
            if let dek = header.unwrapDEK(kek: kek) {
                return try await Self.reconcile(change, dek: dek, storage: storage, cloud: cloud) { self.cloudEnabled() }
            }
        }
        // A later legitimate cloud change can already have superseded both envelopes.
        if cloudEnabled(), let account = try? await cloud.accountIdentifier(), account == change.binding.accountID,
           let remote = try? await cloud.fetchVaultHeader(), remote != change.previous, remote != change.proposed,
           (try? await cloud.accountIdentifier()) == account {
            try storage.resolvePasswordChange(change, committed: false)
        }
        return local
    }

    static func reconcile(_ change: PendingPasswordChange, dek: Data, storage: VaultStore, cloud: any CloudGateway,
                          isCurrent: @MainActor () -> Bool = { true }) async throws -> VaultHeader {
        let accountID = change.binding.accountID
        guard try CloudBinding(accountID: accountID, dek: dek, header: change.previous, generation: change.binding.generation) == change.binding,
              try CloudBinding(accountID: accountID, dek: dek, header: change.proposed, generation: change.binding.generation) == change.updatedBinding,
              change.previous.revision < Int.max, change.proposed.revision == change.previous.revision + 1
        else { throw VaultUnlockError.needsRecovery }
        guard isCurrent(), (try? await cloud.accountIdentifier()) == accountID, isCurrent() else { return change.previous }

        let remote: VaultHeader?
        do {
            guard try await cloud.activeGeneration(account: accountID, vaultID: change.binding.vaultID) == change.binding.generation else { return change.previous }
            remote = try await cloud.fetchVaultHeader()
        } catch {
            return change.previous
        }
        guard (try? await cloud.accountIdentifier()) == accountID, isCurrent() else { return change.previous }
        if remote == change.previous {
            do {
                try await cloud.pushVaultHeader(change.proposed, replacing: change.previous, binding: change.binding)
            } catch {
                return change.previous
            }
        } else if remote != change.proposed {
            try storage.resolvePasswordChange(change, committed: false)
            return change.previous
        }
        guard (try? await cloud.accountIdentifier()) == accountID, isCurrent() else { return change.previous }
        try storage.resolvePasswordChange(change, committed: true)
        return change.proposed
    }

    private func mayReadCloud(account: String, binding: CloudBinding?) async -> Bool {
        guard cloudEnabled(), binding == nil || binding?.accountID == account,
              (try? await cloud.accountIdentifier()) == account else { return false }
        do {
            if let binding, try await cloud.activeGeneration(account: account, vaultID: binding.vaultID) != binding.generation { return false }
            return try storage.cloudBinding() == binding
        } catch { return false }
    }

    private func acceptCloudHeader(_ header: VaultHeader, replacing local: VaultHeader, account: String,
                                   binding: CloudBinding?, dek: Data) throws {
        if let binding {
            let updated = try CloudBinding(accountID: account, dek: dek, header: header, generation: binding.generation)
            try storage.persistCloudBinding(updated, replacing: local, with: header)
        } else {
            try storage.saveVaultHeader(header, replacing: local)
        }
    }

    func refreshHeaderFromCloud(session: VaultSession) async -> VaultHeader? {
        do {
            let binding = try storage.cloudBinding()
            guard cloudEnabled(), let account = try? await cloud.accountIdentifier(),
                  await mayReadCloud(account: account, binding: binding),
                  let remote = try await cloud.fetchVaultHeader(),
                  let local = try storage.vaultHeader(), remote.revision > max(session.header.revision, local.revision),
                  remote.isAuthentic(dek: session.dek), local.dekMatches(session.dek),
                  await mayReadCloud(account: account, binding: binding) else { return nil }
            try acceptCloudHeader(remote, replacing: local, account: account, binding: binding, dek: session.dek)
            return remote
        } catch { return nil }
    }

    /// Publish the tag only for the exact header verified locally. Adding it keeps the revision
    /// available for the next password change, including changes made by older clients.
    private func maintainCloudHeader(for session: VaultSession) {
        let header = session.header
        guard cloudEnabled(), let tag = header.authenticator, header.isAuthentic(dek: session.dek),
              preferences.cleanedCloudHeader != tag, legacyCleanupTask == nil else { return }
        let binding: CloudBinding?
        do { binding = try storage.cloudBinding() } catch { return }
        let legacyKey = header.unwrapLegacyKey(dek: session.dek)
        legacyCleanupTask = Task {
            defer { legacyCleanupTask = nil }
            do {
                let account = try await cloud.accountIdentifier()
                guard await mayReadCloud(account: account, binding: binding),
                      let remote = try await cloud.fetchVaultHeader(),
                      await mayReadCloud(account: account, binding: binding) else { return }
                if remote != header {
                    guard remote == header.withoutAuthenticator else { return }
                    try await cloud.pushVaultHeader(header, replacing: remote, binding: binding)
                }
                if let legacyKey {
                    guard await mayReadCloud(account: account, binding: binding) else { return }
                    try await cloud.deleteLegacyVaultRecords(for: header, legacyKey: legacyKey)
                }
                if await mayReadCloud(account: account, binding: binding) { preferences.cleanedCloudHeader = tag }
            } catch {
                _debugPrint("iCloud header maintenance deferred until the next unlock")
            }
        }
    }

    static func sealBackup(accounts: [AccountData], password: String) async throws -> AccountsFileStruct {
        try await BackupWriter.seal(accounts: accounts, password: password)
    }
}
