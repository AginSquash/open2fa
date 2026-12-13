//
//  ImportViewModel.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 01.05.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation

@MainActor
class ImportViewModel: ObservableObject {
    
    @Published var alertObject: AlertObject? = nil
    let canEnableBiometrics: Bool
    @Published var isEnableLocalKeyChain: Bool
    @Published var enteredPassword = String() {
        didSet {
            if !VaultCryptography.passwordsMatch(oldValue, enteredPassword) { invalidatePreview() }
        }
    }
    @Published var showImportAction = false
    /// When true, accounts are merged into the already open vault.
    var mergeIntoOpenVault = false
    private let app: AppModel
    @Published private var prepared: VaultImport.Prepared?
    var pendingPreview: ImportPreview? {
        guard previewGeneration == app.presentationGeneration else { return nil }
        return resolved
    }
    @Published var selectedUpdates = Set<String>() {
        didSet { resolved = prepared?.preview.resolving(selectedUpdates) }
    }
    private var resolved: ImportPreview?
    private var inputVersion = UUID()
    private var committing = false

    func invalidatePreview() {
        inputVersion = UUID()
        prepared = nil
        previewGeneration = nil
        selectedUpdates = []
        newVaultPassword = ""
        newVaultConfirmation = ""
        if !committing { working = false }
    }
    @Published var newVaultPassword = ""
    @Published var newVaultConfirmation = ""
    @Published private(set) var working = false
    private var previewGeneration: UUID?

    private let afterReading: @MainActor () async -> Void
    init(app: AppModel, afterReading: @escaping @MainActor () async -> Void = {}) {
        self.app = app
        canEnableBiometrics = app.dependencies.biometrics.biometryType != .none
        isEnableLocalKeyChain = canEnableBiometrics
        self.afterReading = afterReading
    }

    var needsNewPassword: Bool {
        !mergeIntoOpenVault && PasswordPolicy.rejectionReason(enteredPassword) != nil
    }

    var canConfirm: Bool {
        guard pendingPreview != nil, !working else { return false }
        if !mergeIntoOpenVault && (needsNewPassword || !newVaultPassword.isEmpty || !newVaultConfirmation.isEmpty) {
            return VaultCryptography.passwordsMatch(newVaultPassword, newVaultConfirmation) && PasswordPolicy.rejectionReason(newVaultPassword) == nil
        }
        return true
    }

    var issues: [ForeignBackup.Issue] { prepared?.issues ?? [] }
    private(set) var isGoogle = false

    func reviewGoogle(_ text: String) throws {
        invalidatePreview()
        isGoogle = true
        mergeIntoOpenVault = true
        accept(try app.importService(merge: true).prepare(google: text))
    }

    func fileImportHandler(_ result: Result<URL, any Error>) {
        guard !committing else { return }
        invalidatePreview()
        do {
            let importer = try app.importService(merge: mergeIntoOpenVault)
            switch try importer.readFile(result.get()) {
            case .plaintext(let data): accept(try importer.prepare(plaintext: data))
            case .backup(let data):
                let version = inputVersion
                let generation = app.presentationGeneration
                Task {
                    guard version == inputVersion, generation == app.presentationGeneration else { return }
                    await importData(data)
                }
            }
        } catch let error as VaultImport.NoValidRows {
            alertObject = .init(title: String(localized: "Error"), message: error.localizedDescription)
        } catch let error as TransferError { showError(error) }
        catch { showError(.readFailed) }
    }

    func showError(_ type: TransferError) {
        alertObject = AlertObject(title: String(localized: "Error"), message: type.localizedDescription)
    }

    func importData(_ data: Data) async {
        guard !committing else { return }
        invalidatePreview()
        let version = inputVersion
        let generation = app.presentationGeneration
        working = true
        defer { if version == inputVersion { working = false } }
        do {
            let importer = try app.importService(merge: mergeIntoOpenVault)
            let input = try await importer.prepare(backup: data, password: enteredPassword)
            await afterReading()
            guard version == inputVersion, generation == app.presentationGeneration else { return }
            accept(input)
        } catch {
            guard version == inputVersion, generation == app.presentationGeneration else { return }
            switch error {
            case BackupReadError.wrongFormat: showError(.wrongFormat)
            case BackupReadError.unsupportedVersion: showError(.unsupportedVersion)
            case BackupReadError.tooLarge: showError(.tooLarge)
            case BackupReadError.wrongPassword: showError(.wrongPassword)
            default: alertObject = .init(title: String(localized: "Error"), message: error.localizedDescription)
            }
        }
    }

    private func accept(_ input: VaultImport.Prepared) {
        previewGeneration = app.presentationGeneration
        prepared = input
        selectedUpdates = []
    }

    func confirmImport() async {
        guard let prepared, canConfirm else { return }
        committing = true
        working = true
        defer { committing = false; working = false }
        do {
            guard let generation = previewGeneration, app.presentationGeneration == generation else { throw AccountEditorError.locked }
            let importer = try app.importService(merge: mergeIntoOpenVault)
            let password = newVaultPassword.isEmpty ? enteredPassword : newVaultPassword
            let attempt = mergeIntoOpenVault ? nil : app.beginUnlock()
            if let attempt { try app.checkUnlock(attempt) }
            let result = try await importer.commit(prepared, confirmedUpdates: selectedUpdates,
                                                   newVaultPassword: password, saveKey: canEnableBiometrics && isEnableLocalKeyChain)
            var message = String(format: String(localized: "Successfully imported %d accounts"), result.added)
            message += "\n" + String(format: String(localized: "Updated accounts: %d"), result.updated)
            message += "\n" + String(format: String(localized: "Skipped accounts: %d"), result.skipped)
            if result.duplicates > 0 {
                message += "\n" + String(format: String(localized: "Duplicates: %d"), result.duplicates)
            }
            if result.declined > 0 {
                message += "\n" + String(format: String(localized: "Updates declined: %d"), result.declined)
            }
            if prepared.isLegacy { message += "\n" + String(localized: "This backup used obsolete MD5 encryption and was re-encrypted.") }
            if let warning = result.quickUnlock.warning { message += "\n" + warning }
            // The import transaction succeeded. Never offer the same write again, even
            // if the scene closed between the durable commit and presentation.
            invalidatePreview()
            if let session = result.session, let attempt {
                app.pendingImportURL = nil
                do { try await app.finishUnlock(session, attempt: attempt) }
                catch AccountEditorError.locked {
                    message += "\n" + String(localized: "The vault is locked. Sign in with your password.")
                } catch {
                    message += "\n" + VaultUnlockError.needsRecovery.userFacingMessage
                }
                app.vaultNotice = message
            }
            enteredPassword = ""
            newVaultPassword = ""
            newVaultConfirmation = ""
            alertObject = .init(title: String(localized: "Imported"), message: message, isSuccessful: true)
        } catch TransferError.importChanged {
            invalidatePreview()
            alertObject = .init(title: String(localized: "Error"), message: TransferError.importChanged.localizedDescription)
        } catch let error as VaultUnlockError { alertObject = .init(title: String(localized: "Error"), message: error.userFacingMessage) }
        catch { alertObject = .init(title: String(localized: "Error"), message: error.localizedDescription) }
    }

    var invalidRows: Int { prepared?.invalidRows ?? 0 }

}

// MARK: - Alerts
extension ImportViewModel {
    struct AlertObject: Identifiable {
        let id = UUID()
        var title: String
        var message: String
        var isSuccessful: Bool = false
    }
}
