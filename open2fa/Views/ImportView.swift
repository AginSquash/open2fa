import SwiftUI
import UniformTypeIdentifiers

struct ImportView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: ImportViewModel
    let importedSuccessfully: (Bool) -> Void
    let fileURL: URL?
    @FocusState private var passwordFocused: Bool

    init(app: AppModel, merge: Bool = false, fileURL: URL? = nil, importedSuccessfully: @escaping (Bool) -> Void) {
        let model = ImportViewModel(app: app)
        model.mergeIntoOpenVault = merge
        _model = StateObject(wrappedValue: model)
        self.fileURL = fileURL
        self.importedSuccessfully = importedSuccessfully
    }

    var body: some View {
        Form {
            Section {
                if let fileURL { Text(fileURL.lastPathComponent) }
                SecureField("Backup password", text: $model.enteredPassword)
                    .accessibilityIdentifier("import.password")
                    .focused($passwordFocused)
                Button(fileURL == nil ? "Select file" : "Read backup") {
                    if let fileURL { model.fileImportHandler(.success(fileURL)) }
                    else { model.showImportAction = true }
                }
                .disabled(model.working)
                .accessibilityIdentifier("import.submit")
            }
            if let preview = model.pendingPreview {
                Section("Review import") {
                    Text("New accounts: \(preview.added.count)")
                    ForEach(preview.added) { Text(label($0)) }
                    Text("Skipped accounts: \(preview.skipped + preview.plan.blocked.count + model.invalidRows)")
                    if !preview.plan.blocked.isEmpty { Text("Conflicting copies or previously deleted accounts were skipped.") }
                    if model.invalidRows > 0 { Text("Unreadable accounts: \(model.invalidRows)") }
                    ForEach(preview.plan.updates) { account in
                        Toggle(isOn: Binding(get: { model.selectedUpdates.contains(account.id) },
                                             set: { selected in
                            if selected { model.selectedUpdates.insert(account.id) }
                            else { model.selectedUpdates.remove(account.id) }
                        })) { Text("Update \(label(account))") }
                    }
                }
                if !model.mergeIntoOpenVault {
                    Section("New vault") {
                        Text("Use the backup password for the new vault, or choose a new password.")
                        SecureField("New password", text: $model.newVaultPassword)
                        SecureField("Confirm new password", text: $model.newVaultConfirmation)
                        if model.needsNewPassword || !model.newVaultPassword.isEmpty,
                           let reason = PasswordPolicy.rejectionReason(model.newVaultPassword) {
                            Text(LocalizedStringKey(reason)).foregroundStyle(.secondary)
                        }
                        Toggle("🔐 Enable FaceID / TouchID", isOn: $model.isEnableLocalKeyChain)
                            .accessibilityIdentifier("import.biometric")
                    }
                }
                Button("Confirm import") { Task { await model.confirmImport() } }
                    .disabled(!model.canConfirm)
                    .accessibilityIdentifier("import.confirm")
            }
        }
        .navigationTitle("Import")
        .autofocus($passwordFocused)
        .fileImporter(isPresented: $model.showImportAction,
                      allowedContentTypes: model.mergeIntoOpenVault ? [.o2fa] + ForeignBackup.fileTypes : [.o2fa],
                      onCompletion: model.fileImportHandler)
        .alert(item: $model.alertObject) { result in
            Alert(title: Text(result.title), message: Text(result.message), dismissButton: .default(Text("OK")) {
                if result.isSuccessful { importedSuccessfully(true); dismiss() }
            })
        }
    }

    private func label(_ account: AccountData) -> String {
        account.issuer.isEmpty ? account.name : "\(account.issuer) (\(account.name))"
    }
}
