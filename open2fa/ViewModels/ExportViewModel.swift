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
    
    private let app: AppModel
    private var exportedCount: Int = 0

    init(app: AppModel) {
        self.app = app
    }
    
    func exportButtonAction() {
        guard !isExporting, let settings = app.settings else { return }
        encryptedFile = nil
        showExportView = false
        exportResult = nil
        isExporting = true
        let password = passwordEntered
        Task {
            defer { isExporting = false }
            do {
                let result = try await settings.exportBackup(password: password)
                try settings.checkExportAuthorization(result.generation)
                self.exportedCount = result.count
                self.encryptedFile = O2FADocument(accountsFileStruct: result.file)
                self.showExportView = true
            } catch TransferError.wrongPassword {
                showError(.wrongPassword)
            } catch let error as VaultUnlockError {
                exportResult = ExportResult(title: String(localized: "Error"), message: error.userFacingMessage)
            } catch {
                exportResult = ExportResult(title: String(localized: "Error"), message: error.localizedDescription)
            }
        }
    }
    
    func showSuccessAlert() {
        self.exportResult = ExportResult(title: String(localized: "Exported!"), message: String(format: String(localized: "Successfully exported %d accounts"), exportedCount), isSuccessful: true)
    }
    
    func showError(_ type: TransferError) {
        self.exportResult = ExportResult(title: String(localized: "Error"), message: type.localizedDescription)
    }
    
    func exportHandler(_ result: Result<URL, any Error>) {
        guard encryptedFile != nil else { return }
        defer {
            encryptedFile = nil
            showExportView = false
        }
        switch result {
        case .success:
            app.settings?.backupFileSaved()
            passwordEntered = ""
            showSuccessAlert()
        case .failure(let error):
            self.exportResult = ExportResult(title: String(localized: "Error"), message: error.localizedDescription )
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
}
