import Foundation
import CloudKit

@MainActor
@Observable
final class SettingsModel {
    var isEnableLocalKeychain = false
    var showKeychainText = false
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
    private var session: VaultSession
    private let vault: VaultService
    private let keychain: KeychainService
    private let sync: SyncCoordinator
    private let cloud: any CloudGateway
    private let repository: AccountRepository
    private let extensionFolder: URL
    private let onSession: (VaultSession) -> Void

    init(session: VaultSession, vault: VaultService, keychain: KeychainService, sync: SyncCoordinator,
         cloud: any CloudGateway, repository: AccountRepository, extensionFolder: URL, onSession: @escaping (VaultSession) -> Void) {
        self.session = session
        self.vault = vault
        self.keychain = keychain
        self.sync = sync
        self.cloud = cloud
        self.repository = repository
        self.extensionFolder = extensionFolder
        self.onSession = onSession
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
        guard !isRollbackKeychain else { isRollbackKeychain = false; return }
        if value {
            do {
                try keychain.setKey(session.dek)
                UserDefaultsService.set(true, forKey: .storageLocalKeychainEnable)
                showKeychainText = false
            } catch {
                isRollbackKeychain = true
                isEnableLocalKeychain = false
                showKeychainText = true
            }
        } else {
            keychain.removeKey()
            UserDefaultsService.set(false, forKey: .storageLocalKeychainEnable)
            showKeychainText = false
        }
    }

    func onChangeCloudSync(_ value: Bool) {
        guard !cloudBusy else { return }
        if (try? vault.storage.cloudReplacement()) != nil {
            changeRemoteData(replacing: false)
            return
        }
        guard value else { stopCloudSync(); return }
        cloudBusy = true
        Task {
            defer { cloudBusy = false }
            do {
                let found = try await CloudVaultPreview.read(from: cloud)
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
        let updated = try await sync.connection.connect(session: session, password: password, account: preview?.account)
        adopt(updated)
        onSession(updated)
        UserDefaultsService.set(true, forKey: .cloudSync)
        await sync.startVerified(pull: true)
    }

    func adopt(_ updated: VaultSession) {
        session = updated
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
        guard !cloudBusy else { return }
        cloudBusy = true
        Task {
            defer { cloudBusy = false }
            do {
                if try vault.storage.cloudReplacement() != nil {
                    try await sync.replacement.resume(session: session)
                } else {
                    guard let preview else { throw VaultUnlockError.headerConflict }
                    try await sync.replacement.begin(preview: preview, session: replacing ? session : nil)
                }
                isEnableCloudSync = UserDefaultsService.get(key: .cloudSync)
                isCloudAlreadyUsed = isEnableCloudSync
                preview = try await CloudVaultPreview.read(from: cloud)
            } catch {
                cloudErrorMessage = CloudVaultPreview.message(for: error)
            }
        }
    }

    func verifyPassword(_ password: String) async -> Bool {
        await vault.verifyPassword(password, session: session)
    }

    func changePassword(current: String, newPassword: String) async throws {
        session = try await vault.changePassword(current: current, newPassword: newPassword, session: session)
        onSession(session)
    }

    func exportBackup(password: String) async throws -> (file: AccountsFileStruct, count: Int) {
        guard try vault.storage.vaultHeader() != nil else { throw VaultUnlockError.needsRecovery }
        guard await verifyPassword(password) else { throw TransferError.wrongPassword }
        let accounts = try await repository.liveAccounts()
        let file = try await VaultService.sealBackup(accounts: accounts, password: password)
        UserDefaultsService.set(Date(), for: .lastBackup)
        backupReminder = false
        return (file, accounts.count)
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
