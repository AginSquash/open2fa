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

enum VaultState {
    case uninitialized
    case needsRecovery
    case v1
    case v2(VaultHeader)
}

@MainActor
final class VaultService {
    nonisolated static let iterations = BackupWriter.iterations
    nonisolated static let backupAAD = BackupWriter.backupAAD

    let keychain: KeychainService
    let storage: VaultStore
    private let cloud: any CloudGateway
    private let biometrics: any BiometricAuthenticating
    private let cloudEnabled: () -> Bool
    /// Best-effort removal of v1 iCloud records after unlock. Exposed so tests can await it.
    private(set) var legacyCleanupTask: Task<Void, Never>?

    init(keychain: KeychainService, storage: VaultStore, cloud: any CloudGateway, biometrics: any BiometricAuthenticating, cloudEnabled: @escaping () -> Bool) {
        self.keychain = keychain
        self.storage = storage
        self.cloud = cloud
        self.biometrics = biometrics
        self.cloudEnabled = cloudEnabled
    }

    func state() -> VaultState {
        guard !storage.migrationFailed else { return .needsRecovery }
        do {
            let header = try storage.vaultHeader()
            let accounts = try storage.accounts()
            if let header { return .v2(header) }
            if keychain.hasV1Vault { return .v1 }
            if !accounts.isEmpty || UserDefaultsService.get(key: .alreadyInited) { return .needsRecovery }
            return .uninitialized
        } catch {
            return .needsRecovery
        }
    }

    func unlock(password: String, saveKey: Bool, enforcePolicy: Bool) async throws -> VaultSession {
        let localState = state()
        if case .needsRecovery = localState { throw VaultUnlockError.needsRecovery }
        if enforcePolicy, let reason = PasswordPolicy.rejectionReason(password) {
            throw VaultUnlockError.weakPassword(reason)
        }
        switch localState {
        case .needsRecovery:
            throw VaultUnlockError.needsRecovery
        case .v2(let header):
            let session = try await unlockV2(password: password, header: header, saveKey: saveKey)
            maintainCloudHeader(for: session)
            return session
        case .v1:
            let session = try await migrateV1(password: password, saveKey: saveKey)
            maintainCloudHeader(for: session)
            return session
        case .uninitialized:
            return try await create(password: password, saveKey: saveKey)
        }
    }

    func unlockWithBiometrics() async throws -> VaultSession {
        if case .needsRecovery = state() { throw VaultUnlockError.needsRecovery }
        let context = try await biometrics.authenticatedContext()
        let session = try session(using: context)
        maintainCloudHeader(for: session)
        return session
    }

    func session(using context: LAContext) throws -> VaultSession {
        let header: VaultHeader
        switch state() {
        case .v2(let stored): header = stored
        case .v1: throw VaultUnlockError.needsPassword
        case .needsRecovery, .uninitialized: throw VaultUnlockError.needsRecovery
        }
        guard let dek = keychain.getKey(context: context) else { throw VaultUnlockError.keyNotSaved }
        guard header.dekMatches(dek) else {
            keychain.removeKey()
            throw VaultUnlockError.wrongPassword
        }
        try header.validate(dek: dek)
        return VaultSession(dek: dek, legacyKey: header.unwrapLegacyKey(dek: dek), header: header)
    }

    private func create(password: String, saveKey: Bool) async throws -> VaultSession {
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
        try storage.saveVaultHeader(header)
        if saveKey { try? keychain.setKey(dek) }
        return VaultSession(dek: dek, legacyKey: nil, header: header)
    }

    private func unlockV2(password: String, header local: VaultHeader, saveKey: Bool) async throws -> VaultSession {
        var opened = local
        let kek = try await CryptoService.deriveKey(password: password, salt: local.salt, iterations: local.iterations)
        let dek: Data
        if let key = local.unwrapDEK(kek: kek) {
            dek = key
        } else {
            guard cloudEnabled(), let remote = try? await cloud.fetchVaultHeader(),
                  remote.isSupported, remote.revision > local.revision else { throw VaultUnlockError.wrongPassword }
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
        if opened != local { try storage.saveVaultHeader(opened) }
        if saveKey && !UserDefaultsService.get(key: .biometricKeyStored) {
            try? keychain.setKey(dek)
        }
        return VaultSession(dek: dek, legacyKey: opened.unwrapLegacyKey(dek: dek), header: opened)
    }

    private func migrateV1(password: String, saveKey: Bool) async throws -> VaultSession {
        let params = keychain.loadParams()
        guard params == .legacy,
              let saltString = keychain.getSalt(),
              let v1Salt = CryptoService.saltData(stored: saltString, isBase64: false),
              let iv = keychain.getIV_KVC(),
              let kvc = keychain.getKVC() else {
            throw VaultUnlockError.needsRecovery
        }
        let v1Key = try await CryptoService.deriveKey(password: password, salt: v1Salt, iterations: params.iterations)
        let v1Crypto = CryptoService(legacyKey: v1Key)
        defer { v1Crypto.wipe() }
        guard v1Crypto.openKVC(iv: iv, kvc: kvc) else { throw VaultUnlockError.wrongPassword }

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

        if cloudEnabled() {
            let winner: VaultHeader
            do {
                winner = try await cloud.claimVaultHeader(header)
            } catch {
                throw VaultUnlockError.cloudUnavailable
            }
            if winner != header {
                let remoteKEK = try await CryptoService.deriveKey(password: password, salt: winner.salt, iterations: winner.iterations)
                guard let remoteDEK = winner.unwrapDEK(kek: remoteKEK), winner.dekMatches(remoteDEK) else {
                    throw VaultUnlockError.wrongPassword
                }
                try winner.validate(dek: remoteDEK)
                header = winner
                if winner.legacyWrapped == nil {
                    guard header.revision < Int.max else { throw VaultUnlockError.needsRecovery }
                    header.legacyWrapped = try VaultHeader.makeLegacyWrapped(v1Key, dek: remoteDEK)
                    header.revision += 1
                    header.authenticate(dek: remoteDEK)
                    try await cloud.pushVaultHeader(header, replacing: winner)
                } else {
                    guard winner.unwrapLegacyKey(dek: remoteDEK) == v1Key else { throw VaultUnlockError.needsRecovery }
                    if header.authenticator == nil { header.authenticate(dek: remoteDEK) }
                }
                dek = remoteDEK
            }
        }

        let crypto = CryptoService(key: dek, legacyKey: v1Key)
        defer { crypto.wipe() }
        let live = try storage.accounts().filter(\.isLive)
        var updates: [AccountBlobUpdate] = []
        for record in live {
            guard let account = AccountData(record: record, cm: crypto) else { throw VaultUnlockError.incompleteVault }
            if record.cipherVersion >= KDFParams.current.cipherVersion { continue }
            updates.append(try Self.reencrypted(account, crypto: crypto))
        }
        try storage.commitMigration(updates: updates, header: header)
        keychain.removeV1Items()
        if saveKey { try? keychain.setKey(dek) } else { keychain.removeKey() }
        return VaultSession(dek: dek, legacyKey: v1Key, header: header)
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

    func changePassword(current: String, newPassword: String, session: VaultSession) async throws -> VaultSession {
        if let reason = PasswordPolicy.rejectionReason(newPassword) {
            throw VaultUnlockError.weakPassword(reason)
        }
        guard await verifyPassword(current, session: session) else { throw VaultUnlockError.wrongPassword }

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
            do {
                try await cloud.pushVaultHeader(header)
            } catch let error as VaultUnlockError {
                throw error
            } catch {
                throw VaultUnlockError.cloudUnavailable
            }
        }
        try storage.saveVaultHeader(header)
        var updated = session
        updated.header = header
        return updated
    }

    func refreshHeaderFromCloud(session: VaultSession) async -> VaultHeader? {
        guard cloudEnabled(),
              let remote = try? await cloud.fetchVaultHeader(),
              let local = try? storage.vaultHeader(),
              remote.revision > max(session.header.revision, local.revision),
              remote.isAuthentic(dek: session.dek), local.dekMatches(session.dek) else { return nil }
        guard (try? storage.saveVaultHeader(remote)) != nil else { return nil }
        return remote
    }

    /// Publish the tag only for the exact header verified locally. Adding it keeps the revision
    /// available for the next password change, including changes made by older clients.
    private func maintainCloudHeader(for session: VaultSession) {
        let header = session.header
        guard cloudEnabled(), let tag = header.authenticator, header.isAuthentic(dek: session.dek),
              UserDefaultsService.cleanedCloudHeader != tag, legacyCleanupTask == nil else { return }
        let legacyKey = header.unwrapLegacyKey(dek: session.dek)
        legacyCleanupTask = Task {
            defer { legacyCleanupTask = nil }
            do {
                guard let remote = try await cloud.fetchVaultHeader(), cloudEnabled() else { return }
                if remote != header {
                    guard remote == header.withoutAuthenticator else { return }
                    try await cloud.pushVaultHeader(header, replacing: remote)
                }
                if let legacyKey {
                    guard cloudEnabled() else { return }
                    try await cloud.deleteLegacyVaultRecords(for: header, legacyKey: legacyKey)
                }
                UserDefaultsService.cleanedCloudHeader = tag
            } catch {
                _debugPrint("iCloud header maintenance deferred until the next unlock")
            }
        }
    }

    static func sealBackup(accounts: [AccountData], password: String) async throws -> AccountsFileStruct {
        try await BackupWriter.seal(accounts: accounts, password: password)
    }
}
