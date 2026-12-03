import Foundation
import CloudKit

@MainActor
@Observable
final class SettingsModel {
    var isEnableLocalKeychain = false
    private(set) var keychainError: String?
    var showKeychainText: Bool { keychainError != nil }
    var isEnableCloudSync = false
    var isCloudAlreadyUsed = false
    var cloudSyncAvailable = true
    var showCloudChoiceAlert = false
    var cloudMergeAllowed = false
    var cloudPassword = ""
    var showCloudPassword = false
    var showReplaceCloudConfirm = false
    private(set) var cloudBusy = false
    var showDeleteCloudConfirm = false
    var cloudErrorMessage: String?
    var hideCodesUntilTap = false
    var widgetNamesEnabled = false
    var autofillEnabled = false
    var backupReminder = false

    private var isRollbackKeychain = false
    private var preview: CloudVaultPreview?
    private let vault: VaultService
    private let keychain: KeychainService
    private let sync: SyncCoordinator
    private let cloud: any CloudGateway
    private let repository: AccountRepository
    private let extensionFolder: URL

    init(vault: VaultService, keychain: KeychainService, sync: SyncCoordinator,
         cloud: any CloudGateway, repository: AccountRepository, extensionFolder: URL) {
        self.vault = vault
        self.keychain = keychain
        self.sync = sync
        self.cloud = cloud
        self.repository = repository
        self.extensionFolder = extensionFolder
        isEnableLocalKeychain = UserDefaultsService.get(key: .storageLocalKeychainEnable)
        isEnableCloudSync = UserDefaultsService.get(key: .cloudSync) && (try? vault.storage.cloudBinding()) != nil
        hideCodesUntilTap = UserDefaultsService.bool(.hideCodesUntilTap)
        widgetNamesEnabled = UserDefaultsService.bool(.widgetNames)
        autofillEnabled = UserDefaultsService.bool(.autofill)
        backupReminder = Self.shouldRemindBackup()
        startupTask = Task {
            await sync.refreshAccountStatus()
            cloudSyncAvailable = sync.accountStatus == .available || sync.accountStatus == nil
            guard cloudSyncAvailable, let found = try? await CloudVaultPreview.read(from: cloud) else { return }
            preview = found
            isCloudAlreadyUsed = found.hasVault
        }
    }

    private(set) var startupTask: Task<Void, Never>?

    var syncStatusText: String {
        if let error = sync.lastError { return error }
        if let date = sync.lastSync ?? UserDefaultsService.date(.lastCloudSync) {
            return String(format: String(localized: "Last synced %@"), date.formatted(date: .abbreviated, time: .shortened))
        }
        if let status = sync.accountStatus, status != .available {
            return String(localized: "iCloud is unreachable. Connect to the internet to continue.")
        }
        return String(localized: "Sync on this device")
    }

    func onChangeLocalKeychain(_ value: Bool) {
        guard let session = try? repository.currentSession() else { return }
        guard !isRollbackKeychain else { isRollbackKeychain = false; return }
        do {
            if value { try keychain.setKey(session.dek) } else { try keychain.removeKey() }
            UserDefaultsService.set(value, forKey: .storageLocalKeychainEnable)
            keychainError = nil
        } catch {
            isRollbackKeychain = true
            isEnableLocalKeychain = !value
            keychainError = error.localizedDescription
        }
    }

    func onChangeCloudSync(_ value: Bool) {
        guard !cloudBusy, repository.activeSession != nil else { return }
        if (try? vault.storage.cloudReplacement()) != nil {
            changeRemoteData(replacing: false)
            return
        }
        guard value else { stopCloudSync(); return }
        cloudBusy = true
        Task {
            defer { cloudBusy = false }
            do {
                let operation = repository.generation
                let found = try await CloudVaultPreview.read(from: cloud)
                try repository.check(operation)
                let session = try repository.currentSession()
                preview = found
                isCloudAlreadyUsed = found.hasVault
                if found.hasVault {
                    cloudMergeAllowed = found.header.map { $0.dekMatches(session.dek) } ??
                        (!found.orphanedAccounts && found.legacy.allSatisfy { legacy in
                            guard let key = session.legacyKey else { return false }
                            let crypto = CryptoService(legacyKey: key)
                            defer { crypto.wipe() }
                            return legacy.canRecover(with: crypto)
                        })
                    showCloudChoiceAlert = true
                } else {
                    cloudMergeAllowed = true
                    try await connect(password: nil)
                }
            } catch VaultUnlockError.needsPassword {
                showCloudPassword = true
            } catch {
                await showConnectionError(error)
            }
        }
    }

    func stopCloudSync() {
        guard repository.activeSession != nil else { return }
        sync.stop()
        UserDefaultsService.set(false, forKey: .cloudSync)
        isEnableCloudSync = false
        sync.connection.invalidate()
    }

    func mergeWithCloud() {
        guard cloudMergeAllowed, !cloudBusy else { return }
        let password = cloudPassword
        cloudPassword = ""
        cloudBusy = true
        Task {
            defer { cloudBusy = false }
            do {
                try await connect(password: password.isEmpty ? nil : password)
            } catch VaultUnlockError.needsPassword {
                showCloudPassword = true
            } catch {
                await showConnectionError(error)
            }
        }
    }

    private func connect(password: String?) async throws {
        let current = try repository.currentSession()
        let operation = repository.generation
        let updated = try await sync.connection.connect(session: current, password: password, account: preview?.account)
        guard repository.generation == operation, repository.activeSession != nil else { throw AccountEditorError.locked }
        adopt(updated)
        UserDefaultsService.set(true, forKey: .cloudSync)
        await sync.startVerified(pull: true)
    }

    func adopt(_ updated: VaultSession) {
        guard repository.activeSession != nil else { return }
        repository.resume(updated)
        if let binding = try? vault.storage.cloudBinding() {
            preview = CloudVaultPreview(account: binding.accountID, header: updated.header, legacy: [])
        }
        isCloudAlreadyUsed = true
        isEnableCloudSync = true
    }

    private func showConnectionError(_ error: Error) async {
        stopCloudSync()
        if case VaultUnlockError.headerConflict = error {
            do {
                preview = try await CloudVaultPreview.read(from: cloud)
                cloudMergeAllowed = false
                isCloudAlreadyUsed = preview?.hasVault == true
                showCloudChoiceAlert = isCloudAlreadyUsed
                if !isCloudAlreadyUsed { cloudErrorMessage = CloudVaultPreview.message(for: error) }
            } catch {
                cloudErrorMessage = CloudVaultPreview.message(for: error)
            }
        } else {
            cloudErrorMessage = CloudVaultPreview.message(for: error)
        }
    }

    func explainRestore() {
        cloudErrorMessage = String(localized: "On a device with an empty vault, choose Restore from iCloud and enter the iCloud vault password. The accounts on this device are kept.")
    }

    func replaceCloudAndEnable() {
        changeRemoteData(replacing: true)
    }

    func deleteRemoteData() {
        changeRemoteData(replacing: false)
    }

    private func changeRemoteData(replacing: Bool) {
        guard !cloudBusy, repository.activeSession != nil else { return }
        cloudBusy = true
        Task {
            defer { cloudBusy = false }
            do {
                if try vault.storage.cloudReplacement() != nil {
                    try await sync.replacement.resume(session: try self.repository.currentSession())
                } else {
                    guard let preview else { throw VaultUnlockError.headerConflict }
                    try await sync.replacement.begin(preview: preview, session: replacing ? try self.repository.currentSession() : nil)
                }
                isEnableCloudSync = UserDefaultsService.get(key: .cloudSync)
                isCloudAlreadyUsed = isEnableCloudSync
                preview = try await CloudVaultPreview.read(from: cloud)
            } catch {
                cloudErrorMessage = CloudVaultPreview.message(for: error)
            }
        }
    }

    private func passwordAuthorization(_ password: String) async throws -> UUID {
        let session = try repository.currentSession()
        let operation = repository.generation
        guard await vault.verifyPassword(password, session: session) else { throw TransferError.wrongPassword }
        try repository.check(operation)
        return operation
    }

    func checkExportAuthorization(_ generation: UUID) throws {
        try repository.check(generation)
    }

    struct SecretAuthorization {
        fileprivate let generation: UUID
        fileprivate let id: String
    }

    func authorizeSecret(id: String, password: String) async throws -> SecretAuthorization {
        let generation = try await passwordAuthorization(password)
        return SecretAuthorization(generation: generation, id: id)
    }

    func authorizeSecret(id: String, biometrics: any BiometricAuthenticating) async throws -> SecretAuthorization {
        let current = try repository.currentSession()
        let generation = repository.generation
        guard UserDefaultsService.get(key: .storageLocalKeychainEnable) else { throw VaultUnlockError.keyNotSaved }
        let context = try await biometrics.authenticatedContext()
        try repository.check(generation)
        let authenticated = try vault.session(using: context)
        guard authenticated.header == current.header, authenticated.dek == current.dek else { throw AccountEditorError.locked }
        return SecretAuthorization(generation: generation, id: id)
    }

    func revealSecret(id: String, authorization: SecretAuthorization) throws -> AccountData {
        try repository.check(authorization.generation)
        guard id == authorization.id, let account = try repository.account(id: id) else { throw AccountEditorError.notFound }
        return account
    }

    func changePassword(current: String, newPassword: String) async throws {
        let session = try repository.currentSession()
        let operation = repository.generation
        let updated = try await vault.changePassword(current: current, newPassword: newPassword, session: session) {
            self.repository.activeSession != nil && self.repository.generation == operation
        }
        guard repository.generation == operation, repository.activeSession != nil else { throw AccountEditorError.locked }
        repository.resume(updated)
    }

    func exportBackup(password: String) async throws -> (file: AccountsFileStruct, count: Int, generation: UUID) {
        let operation = try await passwordAuthorization(password)
        let accounts = try await repository.liveAccounts()
        try repository.check(operation)
        let file = try await VaultService.sealBackup(accounts: accounts, password: password)
        try repository.check(operation)
        UserDefaultsService.set(Date(), for: .lastBackup)
        backupReminder = false
        return (file, accounts.count, operation)
    }

    func setHideCodes(_ value: Bool) {
        hideCodesUntilTap = value
        UserDefaultsService.set(value, for: .hideCodesUntilTap)
    }

    func setWidgetNames(_ value: Bool) {
        widgetNamesEnabled = value
        UserDefaultsService.set(value, for: .widgetNames)
        ExtensionBridge.writeWidget(codes: repository.lastAccounts, enabled: value, folder: extensionFolder)
    }

    func setAutofill(_ value: Bool) {
        let records: [AccountRecord]
        do {
            records = try value ? vault.storage.accounts() : []
        } catch {
            cloudErrorMessage = VaultUnlockError.needsRecovery.userFacingMessage
            return
        }
        autofillEnabled = value
        UserDefaultsService.set(value, for: .autofill)
        let labels = Dictionary(uniqueKeysWithValues: repository.lastAccounts.map { ($0.id, (issuer: $0.issuer, name: $0.name)) })
        ExtensionBridge.writeAutofill(records: records, labels: labels, enabled: value, folder: extensionFolder)
    }

    func dismissBackupReminder() {
        let until = Date().addingTimeInterval(14 * 24 * 60 * 60)
        UserDefaultsService.set(until, for: .backupReminderDismissedUntil)
        backupReminder = false
    }

    private static func shouldRemindBackup() -> Bool {
        guard !UserDefaultsService.get(key: .cloudSync) else { return false }
        if let until = UserDefaultsService.date(.backupReminderDismissedUntil),
           until > Date() {
            return false
        }
        guard let last = UserDefaultsService.date(.lastBackup) else {
            return UserDefaultsService.get(key: .alreadyInited)
        }
        return Date().timeIntervalSince(last) > 14 * 24 * 60 * 60
    }
}
