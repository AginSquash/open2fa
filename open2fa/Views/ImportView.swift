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
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: CalmLayout.sectionSpacing) {
                    sourceSection
                    if let preview = model.pendingPreview {
                        reviewSection(preview)
                        if !model.mergeIntoOpenVault {
                            newVaultSection
                        }
                        Button {
                            Task { await model.confirmImport() }
                        } label: {
                            if model.working {
                                ProgressView()
                                    .tint(CalmColor.inkOnPrimary)
                            } else {
                                Text("Confirm import")
                            }
                        }
                        .buttonStyle(.calmPrimary(height: 52))
                        .disabled(!model.canConfirm)
                        .accessibilityIdentifier(AccessibilityID.importConfirm)
                    }
                }
                .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle("Import")
        .navigationBarTitleDisplayMode(.inline)
        .tint(CalmColor.ink)
        .autofocus($passwordFocused)
        .fileImporter(
            isPresented: $model.showImportAction,
            allowedContentTypes: model.mergeIntoOpenVault ? [.o2fa] + ForeignBackup.fileTypes : [.o2fa],
            onCompletion: model.fileImportHandler
        )
        .alert(item: $model.alertObject) { result in
            Alert(
                title: Text(result.title),
                message: Text(result.message),
                dismissButton: .default(Text("OK")) {
                    if result.isSuccessful {
                        importedSuccessfully(true)
                        dismiss()
                    }
                }
            )
        }
    }

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let fileURL {
                CalmCard(contentPadding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
                    HStack(spacing: 10) {
                        Image(systemName: "doc.fill")
                            .foregroundStyle(CalmColor.ink)
                        Text(fileURL.lastPathComponent)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(CalmColor.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                    }
                }
            }

            CalmTextField(
                title: "Backup password",
                text: $model.enteredPassword,
                isSecure: true,
                accessibilityID: AccessibilityID.importPassword
            )
            .focused($passwordFocused)

            Button {
                if let fileURL {
                    model.fileImportHandler(.success(fileURL))
                } else {
                    model.showImportAction = true
                }
            } label: {
                if model.working {
                    ProgressView()
                        .tint(CalmColor.inkOnPrimary)
                } else {
                    Text(fileURL == nil ? "Select file" : "Read backup")
                }
            }
            .buttonStyle(.calmPrimary(height: 50))
            .disabled(model.working)
            .accessibilityIdentifier(AccessibilityID.importSubmit)
        }
    }

    private func reviewSection(_ preview: ImportPreview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CalmSectionHeader("Review import")

            CalmCard(contentPadding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("New accounts: \(preview.added.count)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CalmColor.ink)

                    ForEach(preview.added) { account in
                        Text(label(account))
                            .font(.footnote)
                            .foregroundStyle(CalmColor.secondary)
                    }

                    Text("Skipped accounts: \(preview.skipped + preview.plan.blocked.count + model.invalidRows)")
                        .font(.footnote)
                        .foregroundStyle(CalmColor.secondary)

                    if !preview.plan.blocked.isEmpty {
                        Text("Conflicting copies or previously deleted accounts were skipped.")
                            .font(.caption)
                            .foregroundStyle(CalmColor.secondary)
                    }
                    if model.invalidRows > 0 {
                        Text("Unreadable accounts: \(model.invalidRows)")
                            .font(.caption)
                            .foregroundStyle(CalmColor.expiring)
                    }

                    if !preview.plan.updates.isEmpty {
                        CalmDivider(leadingInset: 0, trailingInset: 0)
                            .padding(.vertical, 4)
                        ForEach(preview.plan.updates) { account in
                            Toggle(
                                isOn: Binding(
                                    get: { model.selectedUpdates.contains(account.id) },
                                    set: { selected in
                                        if selected { model.selectedUpdates.insert(account.id) }
                                        else { model.selectedUpdates.remove(account.id) }
                                    }
                                )
                            ) {
                                Text("Update \(label(account))")
                                    .font(.subheadline)
                                    .foregroundStyle(CalmColor.ink)
                            }
                            .tint(CalmColor.ink)
                        }
                    }
                }
            }
        }
    }

    private var newVaultSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            CalmSectionHeader("New vault")

            Text("Use the backup password for the new vault, or choose a new password.")
                .font(.footnote)
                .foregroundStyle(CalmColor.secondary)
                .padding(.horizontal, 4)

            CalmTextField(
                title: "New password",
                text: $model.newVaultPassword,
                isSecure: true
            )

            if model.needsNewPassword || !model.newVaultPassword.isEmpty {
                PasswordChecklistCard(password: model.newVaultPassword)
            }

            CalmTextField(
                title: "Confirm new password",
                text: $model.newVaultConfirmation,
                isSecure: true
            )

            CalmCard(contentPadding: EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)) {
                Toggle(isOn: $model.isEnableLocalKeyChain) {
                    Label("Enable FaceID / TouchID", systemImage: "faceid")
                        .font(.body)
                        .foregroundStyle(CalmColor.ink)
                }
                .tint(CalmColor.ink)
                .accessibilityIdentifier(AccessibilityID.importBiometric)
            }
        }
    }

    private func label(_ account: AccountData) -> String {
        account.issuer.isEmpty ? account.name : "\(account.issuer) (\(account.name))"
    }
}
