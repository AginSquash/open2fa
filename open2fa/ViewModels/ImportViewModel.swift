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
    private var pending: ImportPreview?

    init(app: AppModel) {
        self.app = app
    }
 
    func fileImportHandler(_ result: Result<URL, any Error>) {
            switch result {
            case .success(let file):
                let accessing = file.startAccessingSecurityScopedResource()
                defer { if accessing { file.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: file) else { showError(.readFailed); return }
                Task { await importData(data) }
            case .failure(let error):
            self.alertObject = AlertObject(title: String(localized: "Error"), message: error.localizedDescription)
            }
    }
    
    func showError(_ type: TransferError) {
        self.alertObject = AlertObject(title: String(localized: "Error"), message: type.localizedDescription)
    }
    
    func showSuccessAlert(importedAccountCount: Int) {
        self.alertObject = AlertObject(title: String(localized: "Imported"), message: String(format: String(localized: "Successfully imported %d accounts"), importedAccountCount), isSuccessful: true)
    }
    
    func importData(_ data: Data) async {
        let legacy = (try? JSONDecoder().decode(AccountsFileStruct.self, from: data)) == nil
        do {
            let accounts = try await BackupReader.accounts(from: data, password: enteredPassword)
            await commitImport(accounts, legacy: legacy)
        } catch BackupReadError.wrongFormat {
            showError(.wrongFormat)
        } catch {
            showError(.wrongPassword)
        }
    }

    private func commitImport(_ accounts: [AccountData], legacy: Bool) async {
        if mergeIntoOpenVault {
            guard let editor = app.editor else { showError(.wrongFormat); return }
            let preview = editor.previewImport(accounts)
            let names = preview.added.map { $0.issuer.isEmpty ? $0.name : "\($0.issuer) (\($0.name))" }.joined(separator: "\n")
            var message = String(format: String(localized: "Successfully imported %d accounts"), preview.added.count)
            if preview.skipped > 0 {
                message += "\n" + String(format: String(localized: "Skipped %d duplicate accounts"), preview.skipped)
            }
            if !names.isEmpty { message += "\n" + names }
            do {
                try editor.commitImport(preview)
                self.alertObject = AlertObject(title: String(localized: "Imported"), message: message, isSuccessful: true)
            } catch {
                showError(.wrongFormat)
            }
            return
        }
        do {
            if case .uninitialized = app.dependencies.vault.state(), !UserDefaultsService.get(key: .alreadyInited) {
                try app.dependencies.keychain.reset()
            }
            try await app.unlock(password: enteredPassword, saveKey: isEnableLocalKeyChain, enforcePolicy: false)
            try app.importAccounts(accounts)
            UserDefaultsService.set(true, forKey: .alreadyInited)
            UserDefaultsService.set(isEnableLocalKeyChain, forKey: .storageLocalKeychainEnable)
            var message = String(format: String(localized: "Successfully imported %d accounts"), accounts.count)
            if legacy {
                message += "\n" + String(localized: "This backup used obsolete MD5 encryption and was re-encrypted.")
            }
            self.alertObject = AlertObject(title: String(localized: "Imported"), message: message, isSuccessful: true)
        } catch let error as KeychainOperationError {
            alertObject = AlertObject(title: String(localized: "Error"), message: error.localizedDescription)
        } catch let error as VaultUnlockError {
            alertObject = AlertObject(title: String(localized: "Error"), message: error.userFacingMessage)
        } catch {
            showError(.readFailed)
        }
    }
    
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
