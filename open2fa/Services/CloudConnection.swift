import CryptoKit
import Foundation

/// A device-local record of the authenticated header and CloudKit account checked at attachment.
/// Contains no decryption or wrapping key. The vault identifier survives password changes.
struct CloudBinding: Codable, Equatable, Sendable {
    let generation: UUID?
    let accountID: String
    let vaultID: Data
    let headerAuthenticator: Data
    private let headerDigest: Data

    init(accountID: String, dek: Data, header: VaultHeader, generation: UUID? = nil) throws {
        self.generation = generation
        guard !accountID.isEmpty, header.isAuthentic(dek: dek), let tag = header.authenticator else {
            throw VaultUnlockError.headerConflict
        }
        self.accountID = accountID
        vaultID = Data(HMAC<SHA256>.authenticationCode(for: Data("open2fa.cloud.vault-id.v1".utf8),
                                                       using: SymmetricKey(data: dek)))
        headerAuthenticator = tag
        headerDigest = Data(SHA256.hash(data: header.authenticatedBytes()))
    }

    var stateIdentifier: String {
        let digest = SHA256.hash(data: Data(accountID.utf8) + vaultID + Data((generation?.uuidString ?? "").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func matches(_ header: VaultHeader) -> Bool {
        header.authenticator == headerAuthenticator && headerDigest == Data(SHA256.hash(data: header.authenticatedBytes()))
    }
}

@MainActor
final class CloudConnection {
    private let storage: VaultStore
    private let cloud: any CloudGateway
    private var generation = UUID()
    private var revoked = false

    init(storage: VaultStore, cloud: any CloudGateway) {
        self.storage = storage
        self.cloud = cloud
    }

    func cancelPendingConnection() {
        generation = UUID()
    }

    func invalidate() {
        cancelPendingConnection()
        revoked = true
        try? storage.clearCloudBinding()
    }

    func didCompleteReplacement() {
        generation = UUID()
        revoked = false
    }

    /// The background engine can verify this equality while the vault is locked.
    /// A password change or a cloud replacement requires a new authenticated attachment.
    func verifiedBinding() async throws -> CloudBinding? {
        let token = generation
        guard !revoked, try storage.cloudReplacement() == nil, let binding = try storage.cloudBinding(), let local = try storage.vaultHeader(),
              binding.matches(local) else { return nil }
        let currentAccount = try await accountID()
        if currentAccount != binding.accountID {
            if token == generation, try storage.cloudBinding() == binding { invalidate() }
            return nil
        }
        guard try await remoteHeader() == local,
              try await cloud.activeGeneration(account: binding.accountID, vaultID: binding.vaultID) == binding.generation else { return nil }
        try await checkAccount(binding.accountID, generation: token)
        guard !revoked, try storage.cloudBinding() == binding, try storage.vaultHeader() == local else { return nil }
        return binding
    }

    /// First-time attachment and reconnection both inspect the winning server header.
    func connect(session: VaultSession, password: String? = nil, account expectedAccount: String? = nil,
                 allowClaim: Bool = true) async throws -> VaultSession {
        guard try storage.cloudReplacement() == nil else { throw VaultUnlockError.headerConflict }
        var session = session
        guard try storage.vaultHeader() == session.header else { throw VaultUnlockError.headerConflict }
        _ = try storage.accounts()
        try session.header.validate(dek: session.dek)
        let token = UUID()
        generation = token
        let account = try await accountID()
        guard expectedAccount == nil || expectedAccount == account else { throw VaultUnlockError.headerConflict }
        if !allowClaim {
            guard let binding = try storage.cloudBinding(), binding.accountID == account,
                  try await cloud.activeGeneration(account: account, vaultID: binding.vaultID) == binding.generation else {
                throw VaultUnlockError.headerConflict
            }
        }
        if let change = try storage.pendingPasswordChange() {
            guard change.binding.accountID == account else { throw VaultUnlockError.headerConflict }
            let updated = try await VaultService.reconcile(change, dek: session.dek, storage: storage, cloud: cloud,
                                                           isCurrent: { self.generation == token })
            try await checkAccount(account, generation: token)
            guard try storage.pendingPasswordChange() == nil else { throw VaultUnlockError.passwordChangePending }
            session.header = updated
            session.legacyKey = updated.unwrapLegacyKey(dek: session.dek)
        }
        let local = session.header
        let winner: VaultHeader
        if let remote = try await remoteHeader() {
            winner = remote
        } else {
            guard allowClaim else { throw VaultUnlockError.headerConflict }
            winner = try await claimEmptyCloud(session: session, password: password, account: account, token: token)
        }

        let remote = try await authenticated(winner, dek: session.dek, password: password)
        let selected: VaultHeader
        if local.revision > remote.revision {
            selected = try await authenticated(local, dek: session.dek, password: password)
            try preserveLegacyKey(from: remote, in: selected, dek: session.dek)
        } else {
            // At equal revisions the authenticated winner is authoritative, including its password wrapping.
            selected = remote
            try preserveLegacyKey(from: local, in: selected, dek: session.dek)
        }
        return try await finish(selected: selected, replacing: winner, local: local, account: account,
                                token: token, dek: session.dek)
    }

    private func claimEmptyCloud(session: VaultSession, password: String?, account: String, token: UUID) async throws -> VaultHeader {
        let legacy = try await network { try await cloud.fetchPublicEncryptData() }
        if legacy.isEmpty {
            if try await network({ try await cloud.hasCloudAccounts() }) {
                // A concurrent client may have created the header and uploaded its first rows.
                if let winner = try await remoteHeader() { return winner }
                throw VaultUnlockError.headerConflict
            }
        } else {
            guard let key = session.legacyKey else { throw VaultUnlockError.headerConflict }
            let crypto = CryptoService(legacyKey: key)
            defer { crypto.wipe() }
            guard legacy.allSatisfy({ $0.canRecover(with: crypto) }) else { throw VaultUnlockError.headerConflict }
        }
        let candidate = try await authenticated(session.header, dek: session.dek, password: password)
        try await checkAccount(account, generation: token)
        guard try storage.vaultHeader() == session.header else { throw VaultUnlockError.headerConflict }
        return try await network { try await cloud.claimVaultHeader(candidate) }
    }

    /// The local store stays empty until the password opens exactly the header shown for recovery.
    func restore(expected: VaultHeader, password: String, account expectedAccount: String? = nil) async throws -> VaultSession {
        guard try storage.cloudReplacement() == nil, try storage.vaultHeader() == nil, try storage.accounts().isEmpty else { throw VaultUnlockError.headerConflict }
        let token = UUID()
        generation = token
        let account = try await accountID()
        guard expectedAccount == nil || expectedAccount == account else { throw VaultUnlockError.headerConflict }
        guard try await remoteHeader() == expected else { throw VaultUnlockError.headerConflict }
        let dek = try await unwrap(expected, password: password)
        try expected.validate(dek: dek)
        var selected = expected
        if selected.authenticator == nil { selected.authenticate(dek: dek) }
        return try await finish(selected: selected, replacing: expected, local: nil, account: account, token: token, dek: dek)
    }

    private func finish(selected: VaultHeader, replacing remote: VaultHeader, local: VaultHeader?,
                        account: String, token: UUID, dek: Data) async throws -> VaultSession {
        try await checkAccount(account, generation: token)
        guard try storage.vaultHeader() == local else { throw VaultUnlockError.headerConflict }
        if selected != remote {
            do {
                let binding = try storage.cloudBinding()
                try await network { try await cloud.pushVaultHeader(selected, replacing: remote, binding: binding) }
            } catch VaultUnlockError.headerConflict {
                // A peer may have just performed the same unsigned-header upgrade.
                // The exact postcondition below also checks the conflict winner.
            }
        }
        guard try await remoteHeader() == selected else { throw VaultUnlockError.headerConflict }
        try await checkAccount(account, generation: token)
        let identity = try CloudBinding(accountID: account, dek: dek, header: selected)
        let epoch = try await cloud.activeGeneration(account: account, vaultID: identity.vaultID)
        try await checkAccount(account, generation: token)
        guard try storage.cloudReplacement() == nil else { throw VaultUnlockError.headerConflict }
        let binding = try CloudBinding(accountID: account, dek: dek, header: selected, generation: epoch)
        if try storage.cloudBinding()?.stateIdentifier != binding.stateIdentifier {
            let snapshot = try await network { try await cloud.accountSnapshot() }
            guard try await remoteHeader() == selected,
                  try await cloud.activeGeneration(account: account, vaultID: binding.vaultID) == epoch else {
                throw VaultUnlockError.headerConflict
            }
            try await checkAccount(account, generation: token)
            guard try storage.cloudReplacement() == nil else { throw VaultUnlockError.headerConflict }
            try storage.persistCloudBinding(binding, replacing: local, with: selected, snapshot: snapshot)
        } else {
            try storage.persistCloudBinding(binding, replacing: local, with: selected)
        }
        revoked = false
        return VaultSession(dek: dek, legacyKey: selected.unwrapLegacyKey(dek: dek), header: selected)
    }

    private func authenticated(_ header: VaultHeader, dek: Data, password: String?) async throws -> VaultHeader {
        try checkFormat(header)
        guard header.dekMatches(dek) else { throw VaultUnlockError.headerConflict }
        try header.validate(dek: dek)
        if header.authenticator != nil { return header }
        guard let password else { throw VaultUnlockError.needsPassword }
        let unwrapped = try await unwrap(header, password: password)
        guard CryptoService.constantTimeEqual(unwrapped, dek) else { throw VaultUnlockError.headerConflict }
        var signed = header
        signed.authenticate(dek: dek)
        return signed
    }

    private func preserveLegacyKey(from previous: VaultHeader, in selected: VaultHeader, dek: Data) throws {
        if let old = previous.unwrapLegacyKey(dek: dek), selected.unwrapLegacyKey(dek: dek) != old {
            throw VaultUnlockError.headerConflict
        }
    }

    private func unwrap(_ header: VaultHeader, password: String) async throws -> Data {
        try checkFormat(header)
        let kek = try await CryptoService.deriveKey(password: password, salt: header.salt, iterations: header.iterations)
        guard let dek = header.unwrapDEK(kek: kek) else { throw VaultUnlockError.wrongPassword }
        return dek
    }

    private func checkFormat(_ header: VaultHeader) throws {
        guard header.formatVersion == VaultHeader.currentFormat, header.minReaderVersion > 0, header.isSupported,
              header.revision > 0 else { throw VaultUnlockError.needsRecovery }
    }

    private func accountID() async throws -> String {
        let id = try await network { try await cloud.accountIdentifier() }
        guard !id.isEmpty else { throw VaultUnlockError.cloudUnavailable }
        return id
    }

    private func remoteHeader() async throws -> VaultHeader? {
        try await network { try await cloud.fetchVaultHeader() }
    }

    private func checkAccount(_ expected: String, generation token: UUID) async throws {
        guard try await accountID() == expected, token == generation else { throw VaultUnlockError.headerConflict }
    }

    private func network<T: Sendable>(_ operation: @MainActor () async throws -> T) async throws -> T {
        do { return try await operation() }
        catch let error as VaultUnlockError { throw error }
        catch { throw VaultUnlockError.cloudUnavailable }
    }
}
