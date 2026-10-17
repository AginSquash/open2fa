//
//  ExportViewModel.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 02.05.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation

@MainActor
class ExportViewModel: ObservableObject {
    @Published var passwordEntered = String()
    @Published var exportResult: ExportResult? = nil
    @Published var showExportView = false
    @Published var encryptedFile: O2FADocument? = nil
    @Published var isExporting = false
    
    private var exportedCount: Int = 0
    
    func exportButtonAction(core: Core2FA_ViewModel) {
        guard !isExporting else { return }
        isExporting = true
        let password = passwordEntered
        Task {
            defer { isExporting = false }
            do {
                let result = try await core.exportBackup(password: password)
                self.exportedCount = result.count
                self.encryptedFile = O2FADocument(accountsFileStruct: result.file)
                self.showExportView = true
            } catch VaultUnlockError.wrongPassword {
                showError(.DecryptError)
            } catch {
                showError(.cannotEncode)
            }
        }
    }
    
    func showSuccessAlert() {
        self.exportResult = ExportResult(title: "Exported!", message: "Successfully exported \(exportedCount) accounts", isSuccessful: true)
    }
    
    func showError(_ type: AlertType) {
        self.exportResult = ExportResult(title: "Error", message: type.rawValue)
    }
    
    func exportHandler(_ result: Result<URL, any Error>) {
        switch result {
        case .success(let success):
            _debugPrint(success.absoluteURL)
            passwordEntered = ""
            showSuccessAlert()
        case .failure(let error):
            self.exportResult = ExportResult(title: "Error", message: error.localizedDescription )
        }
    }
}

extension ExportViewModel {
    struct ExportResult: Identifiable {
        let id = UUID()
        var title: String
        var message: String
        var isSuccessful: Bool = false
    }
    
    enum AlertType: String {
        case DecryptError = "Wrong password"
        case noSalt = "Cannot find Salt"
        case noIV = "Cannot find IV"
        case noKVC = "Cannot find KVC"
        case cannotEncode = "Cannot encode Accounts"
    }
}
