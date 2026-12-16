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
    private var backupDue = false
    private(set) var lastBackupDate: Date?
    private var backupDeadline: Date?
    private(set) var reconnectRequested = false
    var backupReminder: Bool { backupDue && !isConnected }
    var isConnected: Bool {
        sync.verified != nil && sync.lastError == nil && vault.preferences.get(key: .cloudSync)
    }
    var needsReconnect: Bool {
        reconnectRequested || (sync.verified == nil && vault.preferences.get(key: .cloudReconnect))
    }
    var pendingOperation: String? {
        _ = cloudBusy
        _ = sync.verified
        guard let pending = try? vault.storage.cloudReplacement() else { return nil }
        return pending.target == nil ? String(localized: "iCloud deletion is unfinished.") :
            String(localized: "iCloud replacement is unfinished.")
    }

    func refreshCloudState() {
        reconnectRequested = vault.preferences.get(key: .cloudReconnect)
        isEnableCloudSync = vault.preferences.get(key: .cloudSync) && (try? vault.storage.cloudBinding()) != nil
    }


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
        isEnableLocalKeychain = vault.preferences.get(key: .storageLocalKeychainEnable)
        refreshCloudState()
        hideCodesUntilTap = vault.preferences.bool(.hideCodesUntilTap)
        updateBackupDeadline()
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
        if let pendingOperation { return pendingOperation }
        if needsReconnect { return String(localized: "Reconnect iCloud") }
        guard vault.preferences.get(key: .cloudSync) else { return String(localized: "iCloud sync is off") }
        var messages: [String] = []
        if let error = sync.lastError { messages.append(error) }
        else if !isConnected { messages.append(String(localized: "Checking iCloud connection…")) }
        if conflictCount > 0 { messages.append(String(format: String(localized: "Review iCloud conflicts (%d)"), conflictCount)) }
        if sync.pendingCount > 0 { messages.append(String(format: String(localized: "Waiting to upload: %d"), sync.pendingCount)) }
        if let date = sync.lastSync ?? vault.preferences.date(.lastCloudSync) {
            messages.append(String(format: String(localized: "Last synced %@"), date.formatted(date: .abbreviated, time: .shortened)))
        }
        return messages.isEmpty ? String(localized: "Connected to iCloud") : messages.joined(separator: "\n")
    }

    var cloudWarning: String? {
        if let pendingOperation { return pendingOperation }
        if needsReconnect { return String(localized: "Reconnect iCloud") }
        if vault.preferences.get(key: .cloudSync), sync.lastError != nil { return syncStatusText }
        return nil
    }

    var conflictVersion: UInt64 { sync.inbox.version }

    private var heldPackets: [CloudInbox.HeldPacket] {
        guard repository.activeSession != nil, let binding = try? vault.storage.cloudBinding() else { return [] }
        return (try? sync.inbox.heldPackets(scope: binding.stateIdentifier)) ?? []
    }

    var conflictCount: Int {
        Set(heldPackets.filter { !$0.isPostponed }.map(\.recordID)).count
    }

    var hasPostponedConflicts: Bool { heldPackets.contains(where: \.isPostponed) }

    func setPostponed(_ value: Bool, conflict: CloudConflict) throws {
        try sync.inbox.setPostponed(value, item: conflict, session: repository.currentSession())
    }

    func cloudConflicts() throws -> [CloudConflict] {
        let session = try repository.currentSession()
        guard let binding = try vault.storage.cloudBinding() else { return [] }
        return try sync.inbox.comparisons(scope: binding.stateIdentifier, session: session)
    }

    func resolve(_ conflict: CloudConflict, choice: CloudConflict.Choice) async throws {
        try await sync.inbox.resolve(conflict, choice: choice, repository: repository,
                                     connection: sync.connection, cloud: cloud)
    }

    func onChangeLocalKeychain(_ value: Bool) {
        guard let session = try? repository.currentSession() else { return }
        guard !isRollbackKeychain else { isRollbackKeychain = false; return }
        do {
            if value { try keychain.setKey(session.dek) } else { try keychain.removeKey() }
            vault.preferences.set(value, forKey: .storageLocalKeychainEnable)
            keychainError = nil
        } catch {
            isRollbackKeychain = true
            isEnableLocalKeychain = !value
            keychainError = error.localizedDescription
        }
    }

    func onChangeCloudSync(_ value: Bool) {
        guard !cloudBusy, repository.activeSession != nil else { return }
        guard value else { stopCloudSync(); return }
        if let pendingOperation { cloudErrorMessage = pendingOperation; return }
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
        vault.preferences.set(false, forKey: .cloudReconnect)
        reconnectRequested = false
        vault.preferences.set(false, forKey: .cloudSync)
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
        vault.preferences.set(true, forKey: .cloudSync)
        await sync.startVerified(pull: true)
    }

    func adopt(_ updated: VaultSession) {
        guard repository.activeSession != nil else { return }
        repository.resume(updated)
        if let binding = try? vault.storage.cloudBinding() {
            preview = CloudVaultPreview(account: binding.accountID, header: updated.header, legacy: [])
        }
        isCloudAlreadyUsed = true
        vault.preferences.set(false, forKey: .cloudReconnect)
        reconnectRequested = false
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

    func continuePendingOperation() {
        guard let job = try? vault.storage.cloudReplacement() else { return }
        changeRemoteData(replacing: job.target != nil, continuing: job.id)
    }

    private func changeRemoteData(replacing: Bool, continuing: UUID? = nil) {
        guard !cloudBusy, repository.activeSession != nil else { return }
        cloudBusy = true
        Task {
            defer { cloudBusy = false }
            do {
                if let job = try vault.storage.cloudReplacement() {
                    guard job.id == continuing else { cloudErrorMessage = pendingOperation; return }
                    try await sync.replacement.resume(session: try self.repository.currentSession())
                } else {
                    guard continuing == nil, let preview else { throw VaultUnlockError.headerConflict }
                    try await sync.replacement.begin(preview: preview, session: replacing ? try self.repository.currentSession() : nil)
                }
                isEnableCloudSync = vault.preferences.get(key: .cloudSync)
                isCloudAlreadyUsed = isEnableCloudSync
                preview = try await CloudVaultPreview.read(from: cloud)
            } catch {
                cloudErrorMessage = CloudVaultPreview.message(for: error)
            }
        }
    }

    private var authorization: VaultAuthorization { VaultAuthorization(vault: vault, repository: repository) }

    func checkExportAuthorization(_ generation: UUID) throws { try repository.check(generation) }

    typealias SecretAuthorization = VaultAuthorization.Secret

    func authorizeSecret(id: String, password: String) async throws -> SecretAuthorization {
        try await authorization.authorizeSecret(id: id, password: password)
    }

    func authorizeSecret(id: String, biometrics: any BiometricAuthenticating) async throws -> SecretAuthorization {
        try await authorization.authorizeSecret(id: id, biometrics: biometrics)
    }

    func revealSecret(id: String, authorization token: SecretAuthorization) throws -> AccountData {
        try authorization.revealSecret(id: id, authorization: token)
    }

    func changePassword(current: String, newPassword: String) async throws {
        let session = try repository.currentSession()
        let operation = repository.generation
        let updated = try await vault.changePassword(current: current, newPassword: newPassword, session: session) {
            self.repository.activeSession != nil && self.repository.generation == operation
        }
        guard repository.generation == operation, repository.activeSession != nil else { throw AccountEditorError.locked }
        repository.resume(updated)
        if vault.preferences.get(key: .cloudSync) {
            await sync.startVerified(pull: true)
            refreshCloudState()
        }
    }

    func exportBackup(password: String) async throws -> (data: Data, count: Int, generation: UUID) {
        try await authorization.exportBackup(password: password)
    }

    func backupFileSaved() {
        authorization.backupFileSaved()
        updateBackupDeadline()
    }

    func setHideCodes(_ value: Bool) {
        hideCodesUntilTap = value
        vault.preferences.set(value, for: .hideCodesUntilTap)
    }

    func dismissBackupReminder() {
        let until = Date().addingTimeInterval(14 * 24 * 60 * 60)
        vault.preferences.set(until, for: .backupReminderDismissedUntil)
        updateBackupDeadline()
    }

    func refreshBackupDeadline(now: Date = Date()) {
        if let backupDeadline, backupDeadline <= now { updateBackupDeadline(now: now) }
    }

    private func updateBackupDeadline(now: Date = Date()) {
        let hidden = vault.preferences.date(.backupReminderDismissedUntil) ?? .distantPast
        lastBackupDate = vault.preferences.date(.lastBackup)
        let recent = lastBackupDate?.addingTimeInterval(14 * 24 * 60 * 60) ?? .distantPast
        let deadline = max(hidden, recent)
        backupDeadline = deadline > now ? deadline : nil
        backupDue = deadline <= now && (try? vault.storage.vaultHeader()) != nil
    }
}
