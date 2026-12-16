import SwiftUI
import UniformTypeIdentifiers

struct ImportView: View {
    private let app: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: ImportViewModel
    private let onImported: (() -> Void)?
    let fileURL: URL?
    @FocusState private var passwordFocused: Bool

    init(app: AppModel, merge: Bool = false, fileURL: URL? = nil,
         review: ImportViewModel? = nil, onImported: (() -> Void)? = nil) {
        self.app = app
        let model = review ?? ImportViewModel(app: app)
        model.mergeIntoOpenVault = merge
        _model = StateObject(wrappedValue: model)
        self.fileURL = fileURL
        self.onImported = onImported
    }

    // Restoring a new vault replaces this screen. RootView presents the
    // restore notice. A merge or an error stays in the current navigation stack.
    private var localAlert: Binding<ImportViewModel.AlertObject?> {
        if !model.mergeIntoOpenVault, model.alertObject?.isSuccessful == true { return .constant(nil) }
        return $model.alertObject
    }

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: CalmLayout.sectionSpacing) {
                    if !model.isGoogle { sourceSection }
                    if let preview = model.pendingPreview {
                        reviewSection(preview)
                        if !model.mergeIntoOpenVault {
                            newVaultSection
                        }
                        Button {
                            Task {
                                await model.confirmImport()
                                if !model.mergeIntoOpenVault, model.alertObject?.isSuccessful == true {
                                    onImported?()
                                }
                            }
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
        .disabled(model.working)
        .onChange(of: fileURL) { _, _ in model.invalidatePreview() }
        .onChange(of: app.presentationGeneration) { _, _ in model.invalidatePreview() }
        .navigationTitle("Import")
        .navigationBarTitleDisplayMode(.inline)
        .tint(CalmColor.ink)
        .autofocus($passwordFocused)
        .fileImporter(
            isPresented: $model.showImportAction,
            allowedContentTypes: model.mergeIntoOpenVault ? [.o2fa] + ForeignBackup.fileTypes : [.o2fa],
            onCompletion: model.fileImportHandler
        )
        .alert(item: localAlert) { result in
            Alert(
                title: Text(result.title),
                message: Text(result.message),
                dismissButton: .default(Text("OK")) {
                    if result.isSuccessful {
                        if let onImported { onImported() } else { dismiss() }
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
                titlePlacement: .above,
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

                    Text("Skipped accounts: \(preview.plan.omitted + model.invalidRows)")
                        .font(.footnote)
                        .foregroundStyle(CalmColor.secondary)

                    Text(String(format: String(localized: "Updated accounts: %d"), preview.plan.accepted.count))
                        .font(.footnote)

                    if !preview.plan.blocked.isEmpty {
                        ForEach(Array(preview.plan.blocked.enumerated()), id: \.offset) { _, account in
                            Text(label(account)).font(.footnote)
                        }
                        Text("Conflicting copies or previously deleted accounts were skipped.")
                            .font(.caption)
                            .foregroundStyle(CalmColor.secondary)
                    }
                    if preview.plan.skipped > 0 {
                        Text(String(format: String(localized: "Duplicates: %d"), preview.plan.skipped)).font(.footnote)
                    }
                    ForEach(model.issues) { issue in
                        Text(issue.message).font(.footnote).foregroundStyle(CalmColor.expiring)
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
                                VStack(alignment: .leading) {
                                    Text("Update \(label(account))")
                                    if let start = preview.plan.previousCounters[account.id] {
                                        Text(verbatim: "HOTP \(String(start)) → \(String(account.counter))")
                                    }
                                }
                                .font(.subheadline)
                                .foregroundStyle(CalmColor.ink)
                            }
                            .tint(CalmColor.ink)
                            .accessibilityIdentifier(AccessibilityID.importUpdate)
                        }
                    }
                }
            }
        }
    }

    private var newVaultSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            CalmSectionHeader("New vault")

            Text(model.needsNewPassword
                 ? String(localized: "Choose a stronger password for the new vault. The backup password only unlocks this file.")
                 : model.newVaultPassword.isEmpty
                    ? String(localized: "The new vault will use the backup password. Fill in both fields to change it.")
                    : String(localized: "The new vault will use the new password below."))
                .font(.footnote)
                .foregroundStyle(CalmColor.secondary)
                .padding(.horizontal, 4)

            CalmTextField(
                title: "New password",
                text: $model.newVaultPassword,
                isSecure: true,
                accessibilityID: AccessibilityID.importNewPassword
            )

            if model.needsNewPassword || !model.newVaultPassword.isEmpty {
                PasswordChecklistCard(password: model.newVaultPassword)
            }

            CalmTextField(
                title: "Confirm new password",
                text: $model.newVaultConfirmation,
                isSecure: true,
                accessibilityID: AccessibilityID.importConfirmPassword
            )

            if !model.newVaultConfirmation.isEmpty &&
                !VaultCryptography.passwordsMatch(model.newVaultPassword, model.newVaultConfirmation) {
                Text("Passwords don't match").font(.footnote).foregroundStyle(CalmColor.expiring)
            }
            CalmCard(contentPadding: EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)) {
                Toggle(isOn: $model.isEnableLocalKeyChain) {
                    Label("Enable FaceID / TouchID", systemImage: "faceid")
                        .font(.body)
                        .foregroundStyle(CalmColor.ink)
                }
                .tint(CalmColor.ink)
                .disabled(!model.canEnableBiometrics)
                .accessibilityIdentifier(AccessibilityID.importBiometric)
            }
        }
    }

    private func label(_ account: AccountData) -> String {
        account.issuer.isEmpty ? account.name : "\(account.issuer) (\(account.name))"
    }
}
