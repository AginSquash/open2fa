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
 
    func fileImportHandler(_ result: Result<URL, any Error>) {
            switch result {
            case .success(let file):
                guard file.startAccessingSecurityScopedResource() else { showError(.ReadFileError); return }
                defer { file.stopAccessingSecurityScopedResource() }
                guard let data = try? Data(contentsOf: file) else { showError(.ReadFileError); return }
                Task { await importData(data) }
            case .failure(let error):
                self.alertObject = AlertObject(title: "Error", message: error.localizedDescription)
            }
    }
    
    func showError(_ type: AlertType) {
        self.alertObject = AlertObject(title: "Error", message: type.rawValue)
    }
    
    func showSuccessAlert(importedAccountCount: Int) {
        self.alertObject = AlertObject(title: "Imported", message: "Successfully imported \(importedAccountCount) accounts", isSuccessful: true)
    }
    
    private func importData(_ data: Data) async {
        let legacy = (try? JSONDecoder().decode(AccountsFileStruct.self, from: data)) == nil
        do {
            let accounts = try await BackupReader.accounts(from: data, password: enteredPassword)
            await commitImport(accounts, legacy: legacy)
        } catch BackupReadError.wrongFormat {
            showError(.WrongFormat)
        } catch {
            showError(.DecryptError)
        }
    }

    private func commitImport(_ accounts: [AccountData], legacy: Bool) async {
        if !UserDefaultsService.get(key: .alreadyInited), StorageService.shared.vaultHeader() == nil {
            KeychainService.shared.reset()
        }
        do {
            let core = try await Core2FA_ViewModel.unlock(
                password: enteredPassword,
                saveKey: isEnableLocalKeyChain,
                enforcePolicy: false
            )
            try core.importAccounts(accounts: accounts)
            UserDefaultsService.set(true, forKey: .alreadyInited)
            UserDefaultsService.set(isEnableLocalKeyChain, forKey: .storageLocalKeychainEnable)
            var message = "Successfully imported \(accounts.count) accounts"
            if legacy {
                message += "\n" + NSLocalizedString("This backup used obsolete MD5 encryption and was re-encrypted.", comment: "")
            }
            self.alertObject = AlertObject(title: "Imported", message: message, isSuccessful: true)
        } catch {
            showError(.DecryptError)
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
    enum AlertType: String {
        case ReadFileError = "Unable to read file"
        case DecryptError = "Wrong password"
        case WrongFormat = "File is not in the correct format or is corrupted"
    }
}
