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
    case v1
    case v2(VaultHeader)
}

@MainActor
final class VaultService {
    nonisolated static let iterations = 600_000
    nonisolated static let backupAAD = Data("open2fa.backup.v8".utf8)

    let keychain: KeychainService
    let storage: VaultStore
    private let cloudEnabled: () -> Bool

    init(keychain: KeychainService, storage: VaultStore, cloudEnabled: @escaping () -> Bool) {
        self.keychain = keychain
        self.storage = storage
        self.cloudEnabled = cloudEnabled
    }

    func state() -> VaultState {
        if storage.migrationFailed || (storage.tracksLegacyFile && RealmMigrator.hasUnmigratedFile) {
            if let header = storage.vaultHeader() { return .v2(header) }
            return .uninitialized
        }
        if let header = storage.vaultHeader() { return .v2(header) }
        if keychain.hasV1Vault { return .v1 }
        return .uninitialized
    }

    func unlock(password: String, saveKey: Bool, enforcePolicy: Bool) async throws -> VaultSession {
        if storage.migrationFailed || (storage.tracksLegacyFile && RealmMigrator.hasUnmigratedFile) {
            throw VaultUnlockError.needsRecovery
        }
        if enforcePolicy, let reason = PasswordPolicy.rejectionReason(password) {
            throw VaultUnlockError.weakPassword(reason)
        }
        switch state() {
        case .v2(let header):
            return try await unlockV2(password: password, header: header, saveKey: saveKey)
        case .v1:
            return try await migrateV1(password: password, saveKey: saveKey)
        case .uninitialized:
            if UserDefaultsService.get(key: .alreadyInited) || storage.hasLiveCiphertext() {
                throw VaultUnlockError.needsRecovery
            }
            return try await create(password: password, saveKey: saveKey)
        }
    }

    func unlockWithBiometrics() async throws -> VaultSession {
        let context = try await BiometricAuthService.authenticatedContext()
        return try session(using: context)
    }

    func session(using context: LAContext) throws -> VaultSession {
        guard case .v2(let header) = state() else {
            throw keychain.hasV1Vault ? VaultUnlockError.needsPassword : VaultUnlockError.needsRecovery
        }
        guard let dek = keychain.getKey(context: context) else { throw VaultUnlockError.keyNotSaved }
        guard header.dekMatches(dek) else {
            keychain.removeKey()
            throw VaultUnlockError.wrongPassword
        }
        return VaultSession(dek: dek, legacyKey: header.unwrapLegacyKey(dek: dek), header: header)
    }

    private func create(password: String, saveKey: Bool) async throws -> VaultSession {
        let salt = try CryptoService.randomBytes(16)
        let kek = try await CryptoService.deriveKey(password: password, salt: salt, iterations: Self.iterations)
        let dek = try CryptoService.randomBytes(32)
        let header = VaultHeader(
            iterations: Self.iterations,
            salt: salt,
            wrappedDEK: try VaultHeader.makeWrappedDEK(dek, kek: kek),
            legacyWrapped: nil,
            dekCheck: try VaultHeader.makeCheck(dek: dek)
        )
        try storage.saveVaultHeader(header)
        if saveKey { try? keychain.setKey(dek) }
        return VaultSession(dek: dek, legacyKey: nil, header: header)
    }

    private func unlockV2(password: String, header: VaultHeader, saveKey: Bool) async throws -> VaultSession {
        var header = header
        var dek: Data?
        let kek = try await CryptoService.deriveKey(password: password, salt: header.salt, iterations: header.iterations)
        dek = header.unwrapDEK(kek: kek)

        if dek == nil, cloudEnabled(),
           let remote = try? await CloudKitService.fetchVaultHeader(), remote != header, remote.revision > header.revision {
            let remoteKEK = try await CryptoService.deriveKey(password: password, salt: remote.salt, iterations: remote.iterations)
            if let remoteDEK = remote.unwrapDEK(kek: remoteKEK), header.dekMatches(remoteDEK) {
                try storage.saveVaultHeader(remote)
                header = remote
                dek = remoteDEK
            }
        }
        guard let dek, header.dekMatches(dek) else { throw VaultUnlockError.wrongPassword }
        if saveKey && !UserDefaultsService.get(key: .biometricKeyStored) {
            try? keychain.setKey(dek)
        }
        return VaultSession(dek: dek, legacyKey: header.unwrapLegacyKey(dek: dek), header: header)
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
        let v1Crypto = CryptoService(key: v1Key)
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

        if cloudEnabled() {
            let winner: VaultHeader
            do {
                winner = try await CloudKitService.claimVaultHeader(header)
            } catch {
                throw VaultUnlockError.cloudUnavailable
            }
            if winner != header {
                let remoteKEK = try await CryptoService.deriveKey(password: password, salt: winner.salt, iterations: winner.iterations)
                guard let remoteDEK = winner.unwrapDEK(kek: remoteKEK), winner.dekMatches(remoteDEK) else {
                    throw VaultUnlockError.wrongPassword
                }
                header = winner
                dek = remoteDEK
            }
        }

        let crypto = CryptoService(key: dek, legacyKey: v1Key)
        defer { crypto.wipe() }
        let live = storage.accounts().filter(\.isLive)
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

        var header = session.header
        let salt = try CryptoService.randomBytes(16)
        let kek = try await CryptoService.deriveKey(password: newPassword, salt: salt, iterations: Self.iterations)
        header.salt = salt
        header.iterations = Self.iterations
        header.wrappedDEK = try VaultHeader.makeWrappedDEK(session.dek, kek: kek)
        header.revision += 1

        if cloudEnabled() {
            do {
                try await CloudKitService.pushVaultHeader(header)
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
              let remote = try? await CloudKitService.fetchVaultHeader(),
              remote.revision > session.header.revision,
              remote.dekMatches(session.dek) else { return nil }
        guard (try? storage.saveVaultHeader(remote)) != nil else { return nil }
        return remote
    }

    static func sealBackup(accounts: [AccountData], password: String) async throws -> AccountsFileStruct {
        let salt = try CryptoService.randomBytes(16)
        let key = try await CryptoService.deriveKey(password: password, salt: salt, iterations: iterations)
        let crypto = CryptoService(key: key)
        defer { crypto.wipe() }
        let sealed = try crypto.encrypt(plaintext: try JSONEncoder().encode(accounts), aad: backupAAD)
        return AccountsFileStruct(
            exportKDF: ExportKDF(iterations: iterations, salt: salt.base64EncodedString()),
            iv: [UInt8](sealed.iv),
            accounts: sealed.ciphertext
        )
    }
}
