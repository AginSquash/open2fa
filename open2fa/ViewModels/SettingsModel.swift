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
    var showDeleteCloudConfirm = false
    var cloudErrorMessage: String?
    var hideCodesUntilTap = false
    var widgetNamesEnabled = false
    var autofillEnabled = false
    var backupReminder = false

    private var isRollbackCloud = false
    private var isRollbackKeychain = false
    private var pendingRemoteHeader: VaultHeader?
    private var session: VaultSession
    private let vault: VaultService
    private let keychain: KeychainService
    private let sync: SyncCoordinator
    private let repository: AccountRepository
    private let onSession: (VaultSession) -> Void

    init(session: VaultSession, vault: VaultService, keychain: KeychainService, sync: SyncCoordinator,
         repository: AccountRepository, onSession: @escaping (VaultSession) -> Void) {
        self.session = session
        self.vault = vault
        self.keychain = keychain
        self.sync = sync
        self.repository = repository
        self.onSession = onSession
        isEnableLocalKeychain = UserDefaultsService.get(key: .storageLocalKeychainEnable)
        isEnableCloudSync = UserDefaultsService.get(key: .cloudSync)
        hideCodesUntilTap = UserDefaults.standard.bool(forKey: AppSettings.SettingsKeys.hideCodesUntilTap.rawValue)
        widgetNamesEnabled = UserDefaults.standard.bool(forKey: AppSettings.SettingsKeys.widgetNames.rawValue)
        autofillEnabled = UserDefaults.standard.bool(forKey: AppSettings.SettingsKeys.autofill.rawValue)
        backupReminder = Self.shouldRemindBackup()
        Task { await sync.refreshAccountStatus(); cloudSyncAvailable = sync.accountStatus == .available || sync.accountStatus == nil }
        Task { await loadCloudPresence() }
    }

    var syncStatusText: String {
        if let error = sync.lastError { return error }
        if let date = sync.lastSync ?? UserDefaults.standard.object(forKey: AppSettings.SettingsKeys.lastCloudSync.rawValue) as? Date {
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
        guard !isRollbackCloud else { isRollbackCloud = false; return }
        if value {
            if isCloudAlreadyUsed {
                Task { await prepareCloudChoice() }
            } else {
                enableCloud()
            }
        } else {
            stopCloudSync()
        }
    }

    func stopCloudSync() {
        sync.stop()
        UserDefaultsService.set(false, forKey: .cloudSync)
    }

    func mergeWithCloud() {
        guard cloudMergeAllowed, let remote = pendingRemoteHeader else {
            cloudErrorMessage = String(localized: "This iCloud vault belongs to a different password. It cannot be merged.")
            toggleBackCloud()
            return
        }
        Task {
            do {
                UserDefaultsService.set(true, forKey: .cloudSync)
                if remote.revision > session.header.revision {
                    if let header = await vault.refreshHeaderFromCloud(session: session) {
                        session.header = header
                        onSession(session)
                    }
                } else if session.header.revision > remote.revision {
                    try await CloudKitService.pushVaultHeader(session.header)
                }
                sync.start(pull: true)
                isCloudAlreadyUsed = true
            } catch {
                UserDefaultsService.set(false, forKey: .cloudSync)
                sync.stop()
                cloudErrorMessage = (error as? VaultUnlockError)?.userFacingMessage
                    ?? String(localized: "Could not update iCloud. Sync was not changed.")
                toggleBackCloud()
            }
        }
    }

    func replaceCloudAndEnable() {
        Task {
            do {
                try await sync.deleteRemoteData()
                enableCloud()
            } catch {
                cloudErrorMessage = (error as? LocalizedError)?.errorDescription
                toggleBackCloud()
            }
        }
    }

    func deleteRemoteData() {
        Task {
            do {
                try await sync.deleteRemoteData()
                UserDefaultsService.set(false, forKey: .cloudSync)
                isEnableCloudSync = false
                isCloudAlreadyUsed = false
                pendingRemoteHeader = nil
            } catch {
                cloudErrorMessage = (error as? LocalizedError)?.errorDescription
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
        guard await verifyPassword(password) else { throw TransferError.wrongPassword }
        let accounts = try await repository.liveAccounts()
        let file = try await VaultService.sealBackup(accounts: accounts, password: password)
        UserDefaults.standard.set(Date(), forKey: AppSettings.SettingsKeys.lastBackup.rawValue)
        backupReminder = false
        return (file, accounts.count)
    }

    func setHideCodes(_ value: Bool) {
        hideCodesUntilTap = value
        UserDefaults.standard.set(value, forKey: AppSettings.SettingsKeys.hideCodesUntilTap.rawValue)
    }

    func setWidgetNames(_ value: Bool) {
        widgetNamesEnabled = value
        UserDefaults.standard.set(value, forKey: AppSettings.SettingsKeys.widgetNames.rawValue)
        ExtensionBridge.writeWidget(codes: repository.lastAccounts, enabled: value)
    }

    func setAutofill(_ value: Bool) {
        autofillEnabled = value
        UserDefaults.standard.set(value, forKey: AppSettings.SettingsKeys.autofill.rawValue)
        let labels = Dictionary(uniqueKeysWithValues: repository.lastAccounts.map { ($0.id, (issuer: $0.issuer, name: $0.name)) })
        ExtensionBridge.writeAutofill(records: vault.storage.accounts(), labels: labels, enabled: value)
    }

    func dismissBackupReminder() {
        let until = Date().addingTimeInterval(14 * 24 * 60 * 60)
        UserDefaults.standard.set(until, forKey: AppSettings.SettingsKeys.backupReminderDismissedUntil.rawValue)
        backupReminder = false
    }

    func headerMatches(_ header: VaultHeader) -> Bool {
        header.dekMatches(session.dek)
    }

    private func prepareCloudChoice() async {
        do {
            let header = try await CloudKitService.fetchVaultHeader()
            pendingRemoteHeader = header
            cloudMergeAllowed = header.map { headerMatches($0) } ?? false
            showCloudChoiceAlert = true
        } catch {
            cloudErrorMessage = (error as? LocalizedError)?.errorDescription
            toggleBackCloud()
        }
    }

    private func enableCloud() {
        UserDefaultsService.set(true, forKey: .cloudSync)
        sync.start(pull: false)
        Task {
            do {
                _ = try await CloudKitService.claimVaultHeader(session.header)
                isCloudAlreadyUsed = true
            } catch {
                cloudErrorMessage = (error as? LocalizedError)?.errorDescription
            }
        }
    }

    func toggleBackCloud() {
        isRollbackCloud = true
        isEnableCloudSync.toggle()
    }

    private func loadCloudPresence() async {
        let header = try? await CloudKitService.fetchVaultHeader()
        let legacy = try? await CloudKitService.fetchPublicEncryptData()
        isCloudAlreadyUsed = header != nil || legacy?.isEmpty == false
    }

    private static func shouldRemindBackup() -> Bool {
        guard !UserDefaultsService.get(key: .cloudSync) else { return false }
        if let until = UserDefaults.standard.object(forKey: AppSettings.SettingsKeys.backupReminderDismissedUntil.rawValue) as? Date,
           until > Date() {
            return false
        }
        guard let last = UserDefaults.standard.object(forKey: AppSettings.SettingsKeys.lastBackup.rawValue) as? Date else {
            return UserDefaultsService.get(key: .alreadyInited)
        }
        return Date().timeIntervalSince(last) > 14 * 24 * 60 * 60
    }
}
