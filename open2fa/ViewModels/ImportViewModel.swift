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
    @Published private var prepared: VaultImport.Prepared?
    var pendingPreview: ImportPreview? {
        guard previewGeneration == app.presentationGeneration else { return nil }
        return prepared?.preview
    }
    @Published var selectedUpdates = Set<String>()
    @Published var newVaultPassword = ""
    @Published var newVaultConfirmation = ""
    @Published private(set) var working = false
    private var previewGeneration: UUID?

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
        prepared = nil
        do {
            let importer = try app.importService(merge: mergeIntoOpenVault)
            switch try importer.readFile(result.get()) {
            case .plaintext(let data): accept(try importer.prepare(plaintext: data))
            case .backup(let data): Task { await importData(data) }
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
        prepared = nil
        defer { working = false }
        let generation = app.presentationGeneration
        do {
            let importer = try app.importService(merge: mergeIntoOpenVault)
            let input = try await importer.prepare(backup: data, password: enteredPassword)
            guard generation == app.presentationGeneration else { throw AccountEditorError.locked }
            accept(input)
        } catch BackupReadError.wrongFormat { showError(.wrongFormat) }
        catch BackupReadError.unsupportedVersion { showError(.unsupportedVersion) }
        catch BackupReadError.tooLarge { showError(.tooLarge) }
        catch BackupReadError.wrongPassword { showError(.wrongPassword) }
        catch { alertObject = .init(title: String(localized: "Error"), message: error.localizedDescription) }
    }

    private func accept(_ input: VaultImport.Prepared) {
        previewGeneration = app.presentationGeneration
        selectedUpdates = []
        prepared = input
    }

    func confirmImport() async {
        guard let prepared, canConfirm else { return }
        working = true
        defer { working = false }
        do {
            guard let generation = previewGeneration, app.presentationGeneration == generation else { throw AccountEditorError.locked }
            let importer = try app.importService(merge: mergeIntoOpenVault)
            let password = newVaultPassword.isEmpty ? enteredPassword : newVaultPassword
            let attempt = mergeIntoOpenVault ? nil : app.beginUnlock()
            if let attempt { try app.checkUnlock(attempt) }
            let result = try await importer.commit(prepared, confirmedUpdates: selectedUpdates,
                                                   newVaultPassword: password, saveKey: isEnableLocalKeyChain)
            if let session = result.session {
                guard let attempt else { throw AccountEditorError.locked }
                try await app.finishUnlock(session, attempt: attempt)
            }
            var message = String(format: String(localized: "Successfully imported %d accounts"), result.added)
            message += "\n" + String(format: String(localized: "Updated accounts: %d"), result.updated)
            message += "\n" + String(format: String(localized: "Skipped accounts: %d"), result.skipped)
            if prepared.isLegacy { message += "\n" + String(localized: "This backup used obsolete MD5 encryption and was re-encrypted.") }
            self.prepared = nil
            enteredPassword = ""
            newVaultPassword = ""
            newVaultConfirmation = ""
            alertObject = .init(title: String(localized: "Imported"), message: message, isSuccessful: true)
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
