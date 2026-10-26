//
//  VaultService.swift
//  open2fa
//
//  Owns the vault lifecycle: create, unlock, v1 -> v2 migration, password change, header sync.
//  Scheme: records are encrypted with a random DEK. The password only wraps the DEK, so changing it
//  rewrites the header and never touches (or re-syncs) the records.
//

import Foundation
import LocalAuthentication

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
enum VaultService {
    nonisolated static let iterations = 600_000

    /// Replaceable in tests.
    static var keychain: KeychainService = .shared
    static var storage: StorageService = .shared
    private static var cloudEnabled: Bool { UserDefaultsService.get(key: .cloudSync) }

    // MARK: State

    static func state() -> VaultState {
        if let header = storage.vaultHeader() { return .v2(header) }
        if keychain.hasV1Vault { return .v1 }
        return .uninitialized
    }

    // MARK: Unlock

    static func unlock(password: String, saveKey: Bool, enforcePolicy: Bool) async throws -> VaultSession {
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

    static func unlockWithBiometrics() async throws -> VaultSession {
        let context = try await BiometricAuthService.authenticatedContext()
        return try session(using: context)
    }

    /// Reads the DEK with an already-evaluated context (also used to re-lock after a timeout).
    static func session(using context: LAContext) throws -> VaultSession {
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

    // MARK: Create

    private static func create(password: String, saveKey: Bool) async throws -> VaultSession {
        let salt = try CryptoService.randomBytes(16)
        let kek = try await CryptoService.deriveKey(password: password, salt: salt, iterations: iterations)
        let dek = try CryptoService.randomBytes(32)
        let header = VaultHeader(
            iterations: iterations,
            salt: salt,
            wrappedDEK: try VaultHeader.makeWrappedDEK(dek, kek: kek),
            legacyWrapped: nil,
            dekCheck: try VaultHeader.makeCheck(dek: dek)
        )
        try storage.saveVaultHeader(header)
        if saveKey { try? keychain.setKey(dek) }
        return VaultSession(dek: dek, legacyKey: nil, header: header)
    }

    // MARK: Unlock v2

    private static func unlockV2(password: String, header: VaultHeader, saveKey: Bool) async throws -> VaultSession {
        var header = header
        var dek: Data?
        let kek = try await CryptoService.deriveKey(password: password, salt: header.salt, iterations: header.iterations)
        dek = header.unwrapDEK(kek: kek)

        if dek == nil, cloudEnabled,
           let remote = try? await CloudKitService.fetchVaultHeader(), remote != header, remote.revision > header.revision {
            // The password may have been changed on another device. Accept the newer header only if
            // the entered password opens it and it wraps the same DEK as ours.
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

    // MARK: Migration v1 -> v2

    private static func migrateV1(password: String, saveKey: Bool) async throws -> VaultSession {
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
        let kek = try await CryptoService.deriveKey(password: password, salt: salt, iterations: iterations)
        var dek = try CryptoService.randomBytes(32)
        var header = VaultHeader(
            iterations: iterations,
            salt: salt,
            wrappedDEK: try VaultHeader.makeWrappedDEK(dek, kek: kek),
            legacyWrapped: try VaultHeader.makeLegacyWrapped(v1Key, dek: dek),
            dekCheck: try VaultHeader.makeCheck(dek: dek)
        )

        // Claim the header in iCloud before touching any record, so two devices upgrading at the same
        // time end up on one DEK instead of two incompatible ones.
        if cloudEnabled {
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
        let live = storage.fetch(by: AccountObject.self).filter { !$0.isDeleted && $0.account_data?.isEmpty == false }
        var updates: [AccountBlobUpdate] = []
        for object in live {
            guard let account = AccountData(object, cm: crypto) else { throw VaultUnlockError.incompleteVault }
            if object.cipherVersion >= KDFParams.current.cipherVersion { continue }
            updates.append(try reencrypted(account, crypto: crypto))
        }
        try storage.commitMigration(updates: updates, header: header)

        keychain.removeV1Items()
        if saveKey { try? keychain.setKey(dek) } else { keychain.removeKey() }
        return VaultSession(dek: dek, legacyKey: v1Key, header: header)
    }

    /// Builds the v2 blob for an account.
    static func reencrypted(_ account: AccountData, crypto: CryptoService) throws -> AccountBlobUpdate {
        let encoded = try JSONEncoder().encode(account)
        let sealed = try crypto.encrypt(plaintext: encoded, aad: Data(account.id.utf8))
        return AccountBlobUpdate(
            id: account.id,
            iv: sealed.iv,
            accountData: sealed.ciphertext,
            cipherVersion: KDFParams.current.cipherVersion
        )
    }

    // MARK: Password

    static func verifyPassword(_ password: String, session: VaultSession) async -> Bool {
        guard let kek = try? await CryptoService.deriveKey(password: password, salt: session.header.salt, iterations: session.header.iterations),
              let dek = session.header.unwrapDEK(kek: kek) else { return false }
        return CryptoService.constantTimeEqual(dek, session.dek)
    }

    /// Rewraps the DEK. Records are untouched.
    static func changePassword(current: String, newPassword: String, session: VaultSession) async throws -> VaultSession {
        if let reason = PasswordPolicy.rejectionReason(newPassword) {
            throw VaultUnlockError.weakPassword(reason)
        }
        guard await verifyPassword(current, session: session) else { throw VaultUnlockError.wrongPassword }

        var header = session.header
        let salt = try CryptoService.randomBytes(16)
        let kek = try await CryptoService.deriveKey(password: newPassword, salt: salt, iterations: iterations)
        header.salt = salt
        header.iterations = iterations
        header.wrappedDEK = try VaultHeader.makeWrappedDEK(session.dek, kek: kek)
        header.revision += 1

        if cloudEnabled {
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

    // MARK: Cloud header

    /// Adopts a newer header (password changed elsewhere) if it wraps our DEK. Returns it when adopted.
    static func refreshHeaderFromCloud(session: VaultSession) async -> VaultHeader? {
        guard cloudEnabled,
              let remote = try? await CloudKitService.fetchVaultHeader(),
              remote.revision > session.header.revision,
              remote.dekMatches(session.dek) else { return nil }
        guard (try? storage.saveVaultHeader(remote)) != nil else { return nil }
        return remote
    }

    // MARK: Backup (independent of the vault: own salt, own key)

    nonisolated static let backupAAD = Data("open2fa.backup.v8".utf8)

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
