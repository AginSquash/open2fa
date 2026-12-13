import Foundation
import LocalAuthentication

/// Sensitive operations share the same session owner as the editor and lock controller.
@MainActor
struct VaultAuthorization {
    let vault: VaultService
    let repository: AccountRepository

    struct Secret {
        fileprivate let generation: UUID
        fileprivate let id: String
    }

    func verify(password: String) async throws -> UUID {
        let session = try repository.currentSession()
        let operation = repository.generation
        guard await vault.verifyPassword(password, session: session) else { throw TransferError.wrongPassword }
        try repository.check(operation)
        return operation
    }

    func authorizeSecret(id: String, password: String) async throws -> Secret {
        let operation = try await verify(password: password)
        return Secret(generation: operation, id: id)
    }

    func authorizeSecret(id: String, biometrics: any BiometricAuthenticating) async throws -> Secret {
        let current = try repository.currentSession()
        let operation = repository.generation
        guard vault.preferences.get(key: .storageLocalKeychainEnable) else { throw VaultUnlockError.keyNotSaved }
        let context = try await biometrics.authenticatedContext()
        defer { context.invalidate() }
        try repository.check(operation)
        let authenticated = try vault.session(using: context)
        guard authenticated.header == current.header, authenticated.dek == current.dek else { throw AccountEditorError.locked }
        return Secret(generation: operation, id: id)
    }

    func revealSecret(id: String, authorization: Secret) throws -> AccountData {
        try repository.check(authorization.generation)
        guard id == authorization.id, let account = try repository.account(id: id) else { throw AccountEditorError.notFound }
        return account
    }

    func exportBackup(password: String) async throws -> (file: AccountsFileStruct, count: Int, generation: UUID) {
        let operation = try await verify(password: password)
        let accounts = try await repository.liveAccounts()
        try repository.check(operation)
        let file = try await VaultService.sealBackup(accounts: accounts, password: password)
        try repository.check(operation)
        return (file, accounts.count, operation)
    }

    func backupFileSaved(at date: Date = Date()) {
        vault.preferences.set(date, for: .lastBackup)
    }
}

struct ImportPreview: Identifiable {
    let id = UUID()
    let plan: ImportPlan
    let baseline: [AccountRecord]
    var added: [AccountData] { plan.added }
    var skipped: Int { plan.skipped }

    func resolving(_ selection: Set<String>) -> Self {
        Self(plan: plan.resolving(selection), baseline: baseline)
    }

    func validated(_ selection: Set<String>) throws -> Self {
        let result = resolving(selection)
        guard Set(result.plan.accepted.map(\.id)) == selection else { throw TransferError.importChanged }
        return result
    }
}

@MainActor
struct VaultImport {
    let vault: VaultService
    /// Nil selects a new vault. The store must still be empty at confirmation.
    let repository: AccountRepository?

    struct Prepared {
        let preview: ImportPreview
        let invalidRows: Int
        let isLegacy: Bool
        fileprivate let vault: ObjectIdentifier
        fileprivate let generation: UUID?
    }

    struct Result {
        let session: VaultSession?
        let quickUnlock: VaultOpenResult.QuickUnlock
        let added: Int
        let updated: Int
        let skipped: Int
    }

    enum FileContents {
        case backup(Data)
        case plaintext(Data)
    }

    func readFile(_ file: URL) throws -> FileContents {
        let accessing = file.startAccessingSecurityScopedResource()
        defer { if accessing { file.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: min(64 * 1024, BackupReader.byteLimit + 1 - data.count)), !chunk.isEmpty {
            data += chunk
            guard data.count <= BackupReader.byteLimit else { throw TransferError.tooLarge }
        }
        if repository != nil, ["json", "2fas", "txt"].contains(file.pathExtension.lowercased()) { return .plaintext(data) }
        return .backup(data)
    }

    func prepare(plaintext data: Data) throws -> Prepared {
        guard repository != nil else { throw TransferError.wrongFormat }
        guard data.count <= BackupReader.byteLimit else { throw TransferError.tooLarge }
        return try prepare(ForeignBackup.accounts(from: data), skipped: 0, legacy: false)
    }

    func prepare(backup data: Data, password: String) async throws -> Prepared {
        let operation = repository?.generation
        let backup = try await BackupReader.read(data, password: password)
        if let operation { try repository?.check(operation) }
        return try prepare(backup.accounts, skipped: backup.skipped, legacy: backup.isLegacy)
    }

    private func prepare(_ accounts: [AccountData], skipped: Int, legacy: Bool) throws -> Prepared {
        let preview: ImportPreview
        if let repository {
            preview = try repository.previewImport(accounts)
        } else {
            guard case .uninitialized = vault.state() else { throw VaultUnlockError.needsRecovery }
            preview = ImportPreview(plan: ImportPlan(incoming: accounts, existing: []), baseline: [])
        }
        return Prepared(preview: preview, invalidRows: skipped, isLegacy: legacy,
                        vault: ObjectIdentifier(vault), generation: repository?.generation)
    }

    func commit(_ input: Prepared, confirmedUpdates: Set<String>, newVaultPassword: String, saveKey: Bool) async throws -> Result {
        guard input.vault == ObjectIdentifier(vault), input.generation == repository?.generation else { throw AccountEditorError.locked }
        let preview = try input.preview.validated(confirmedUpdates)
        let updates = preview.plan.accepted
        let opened: VaultOpenResult?
        if let repository, let operation = input.generation {
            try repository.check(operation)
            try repository.commitImport(preview, confirmedUpdates: confirmedUpdates)
            opened = nil
        } else {
            guard case .uninitialized = vault.state() else { throw VaultUnlockError.needsRecovery }
            opened = try await vault.createForImport(password: newVaultPassword, saveKey: saveKey, accounts: preview.added)
        }
        return Result(session: opened?.session, quickUnlock: opened?.quickUnlock ?? .unchanged, added: preview.added.count, updated: updates.count,
                      skipped: preview.plan.omitted + input.invalidRows)
    }
}

/// Holds a successful biometric challenge until the foreground scene can display secrets.
@MainActor
final class VaultReauthentication {
    private let vault: VaultService
    private let repository: AccountRepository
    private let biometrics: any BiometricAuthenticating
    private var challenge = UUID()
    private var approval: (context: LAContext, generation: UUID)?

    init(vault: VaultService, repository: AccountRepository, biometrics: any BiometricAuthenticating) {
        self.vault = vault
        self.repository = repository
        self.biometrics = biometrics
    }

    func invalidate() {
        challenge = UUID()
        approval?.context.invalidate()
        approval = nil
    }

    func authenticate() async -> Bool {
        invalidate()
        guard repository.isBound else { return false }
        let pending = challenge
        let generation = repository.generation
        guard let context = try? await biometrics.authenticatedContext() else { return false }
        guard challenge == pending, repository.generation == generation else {
            context.invalidate()
            return false
        }
        approval = (context, generation)
        return true
    }

    func restore() -> Bool {
        guard repository.isBound else { invalidate(); return false }
        if let approval {
            defer { invalidate() }
            guard approval.generation == repository.generation,
                  let session = try? vault.session(using: approval.context) else { return false }
            repository.resume(session)
        }
        return repository.restoreAfterGrace()
    }
}
