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
    @Published var isEnableLocalKeyChain: Bool = true
    @Published var enteredPassword = String()
    @Published var showImportAction = false
    /// When true, accounts are merged into the already open vault.
    var mergeIntoOpenVault = false
    private let app: AppModel
    @Published private(set) var pendingPreview: ImportPreview?
    @Published var selectedUpdates = Set<String>()
    @Published var newVaultPassword = ""
    @Published var newVaultConfirmation = ""
    @Published private(set) var working = false
    private weak var previewOwner: AccountEditorModel?
    private var previewGeneration: UUID?
    private var skippedInput = 0
    private var isLegacy = false

    init(app: AppModel) { self.app = app }

    var needsNewPassword: Bool {
        !mergeIntoOpenVault && PasswordPolicy.rejectionReason(enteredPassword) != nil
    }

    var canConfirm: Bool {
        guard pendingPreview != nil, !working else { return false }
        if !mergeIntoOpenVault && (needsNewPassword || !newVaultPassword.isEmpty) {
            return newVaultPassword == newVaultConfirmation && PasswordPolicy.rejectionReason(newVaultPassword) == nil
        }
        return true
    }

    func fileImportHandler(_ result: Result<URL, any Error>) {
        guard !working else { return }
        pendingPreview = nil
        do {
            let file = try result.get()
            let accessing = file.startAccessingSecurityScopedResource()
            defer { if accessing { file.stopAccessingSecurityScopedResource() } }
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            var data = Data()
            while let chunk = try handle.read(upToCount: min(64 * 1024, BackupReader.byteLimit + 1 - data.count)), !chunk.isEmpty {
                data += chunk
                guard data.count <= BackupReader.byteLimit else { showError(.tooLarge); return }
            }
            if mergeIntoOpenVault, ["json", "2fas", "txt"].contains(file.pathExtension.lowercased()) {
                try prepare(ForeignBackup.accounts(from: data), skipped: 0, legacy: false)
            } else {
                Task { await importData(data) }
            }
        } catch let error as TransferError { showError(error) }
        catch { showError(.readFailed) }
    }

    func showError(_ type: TransferError) {
        alertObject = AlertObject(title: String(localized: "Error"), message: type.localizedDescription)
    }

    func importData(_ data: Data) async {
        guard !working else { return }
        working = true
        pendingPreview = nil
        defer { working = false }
        let sourceEditor = app.editor
        let generation = app.presentationGeneration
        do {
            let backup = try await BackupReader.read(data, password: enteredPassword)
            guard generation == app.presentationGeneration, !mergeIntoOpenVault || (sourceEditor != nil && sourceEditor === app.editor) else { throw AccountEditorError.locked }
            try prepare(backup.accounts, skipped: backup.skipped, legacy: backup.isLegacy)
        } catch BackupReadError.wrongFormat { showError(.wrongFormat) }
        catch BackupReadError.unsupportedVersion { showError(.unsupportedVersion) }
        catch BackupReadError.tooLarge { showError(.tooLarge) }
        catch BackupReadError.wrongPassword { showError(.wrongPassword) }
        catch { alertObject = .init(title: String(localized: "Error"), message: error.localizedDescription) }
    }

    private func prepare(_ accounts: [AccountData], skipped: Int, legacy: Bool) throws {
        if mergeIntoOpenVault {
            guard let editor = app.editor else { throw AccountEditorError.locked }
            pendingPreview = try editor.previewImport(accounts)
            previewOwner = editor
        } else {
            guard case .uninitialized = app.dependencies.vault.state() else { throw VaultUnlockError.needsRecovery }
            pendingPreview = ImportPreview(plan: ImportPlan(incoming: accounts, existing: []), baseline: [])
        }
        previewGeneration = app.presentationGeneration
        selectedUpdates = []
        skippedInput = skipped
        isLegacy = legacy
    }

    func confirmImport() async {
        guard let preview = pendingPreview, canConfirm else { return }
        working = true
        defer { working = false }
        do {
            guard let generation = previewGeneration, app.presentationGeneration == generation else { throw AccountEditorError.locked }
            let applied = preview.plan.updates.filter { selectedUpdates.contains($0.id) }
            if mergeIntoOpenVault {
                guard let editor = app.editor, editor === previewOwner else { throw AccountEditorError.locked }
                try editor.commitImport(preview, confirmedUpdates: selectedUpdates)
            } else {
                guard case .uninitialized = app.dependencies.vault.state() else { throw VaultUnlockError.needsRecovery }
                let password = newVaultPassword.isEmpty ? enteredPassword : newVaultPassword
                let session = try await app.dependencies.vault.createForImport(password: password, saveKey: isEnableLocalKeyChain,
                                                                             accounts: preview.added)
                guard app.presentationGeneration == generation else { throw AccountEditorError.locked }
                try await app.finishUnlock(session)
                UserDefaultsService.set(true, forKey: .alreadyInited)
                UserDefaultsService.set(isEnableLocalKeyChain, forKey: .storageLocalKeychainEnable)
            }
            var message = String(format: String(localized: "Successfully imported %d accounts"), preview.added.count)
            message += "\n" + String(format: String(localized: "Updated accounts: %d"), applied.count)
            message += "\n" + String(format: String(localized: "Skipped accounts: %d"),
                                     preview.skipped + preview.plan.blocked.count + preview.plan.updates.count - applied.count + skippedInput)
            if isLegacy { message += "\n" + String(localized: "This backup used obsolete MD5 encryption and was re-encrypted.") }
            pendingPreview = nil
            enteredPassword = ""
            newVaultPassword = ""
            newVaultConfirmation = ""
            alertObject = .init(title: String(localized: "Imported"), message: message, isSuccessful: true)
        } catch let error as VaultUnlockError { alertObject = .init(title: String(localized: "Error"), message: error.userFacingMessage) }
        catch { alertObject = .init(title: String(localized: "Error"), message: error.localizedDescription) }
    }

    var invalidRows: Int { skippedInput }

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
