import SwiftUI
import UniformTypeIdentifiers

/// Encrypted `.o2fa` (AES-256 v8) backup wizard (`Col 10 · Backup`).
/// Plaintext `otpauth://` export is intentionally omitted (Section 2.1).
struct BackupWizardView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: ExportViewModel
    @FocusState private var passwordFocused: Bool

    init(app: AppModel) {
        _viewModel = StateObject(wrappedValue: ExportViewModel(app: app))
    }

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            ScrollView {
                VStack(spacing: CalmLayout.sectionSpacing) {
                    heroCard
                    if app.codes.undecryptableCount == 0 {
                        formatCard
                        passwordSection
                        submitSection
                    }
                }
                .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle("Backup")
        .navigationBarTitleDisplayMode(.inline)
        .tint(CalmColor.ink)
        .autofocus($passwordFocused)
        .alert(item: $viewModel.exportResult) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text("OK")) {
                    if alert.isSuccessful { dismiss() }
                }
            )
        }
        .fileExporter(
            isPresented: $viewModel.showExportView,
            document: viewModel.encryptedFile,
            contentType: .o2fa,
            defaultFilename: "encrypted",
            onCompletion: viewModel.exportHandler
        )
    }

    private var heroCard: some View {
        CalmCard(
            cornerRadius: CalmLayout.heroCardCornerRadius,
            contentPadding: EdgeInsets(top: 24, leading: 20, bottom: 22, trailing: 20)
        ) {
            VStack(spacing: 12) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(CalmColor.ink)
                    .frame(width: 56, height: 56)
                    .background(CalmColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityHidden(true)

                Text("Back up your codes")
                    .font(CalmTypography.cardTitle)
                    .foregroundStyle(CalmColor.ink)

                // Export rejects incomplete snapshots. Explain this before asking
                // for a password or promising a backup of only the readable rows.
                Group {
                    if app.codes.undecryptableCount > 0 {
                        Text("Open2FA can’t read some accounts. Recover them before creating a backup.")
                            .accessibilityIdentifier(AccessibilityID.exportUnavailable)
                    } else {
                        Text(String(format: String(localized: "%d accounts will be saved to an encrypted file."), app.codes.codes.count))
                    }
                }
                .font(.subheadline)
                .foregroundStyle(CalmColor.secondary)
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var formatCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)) {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(CalmColor.copied)
                    .frame(width: 38, height: 38)
                    .background(CalmColor.copiedSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Encrypted .o2fa (AES-256)")
                        .font(CalmTypography.issuer)
                        .foregroundStyle(CalmColor.ink)
                    Text("All your codes remain encrypted with AES-256 using your master password.")
                        .font(CalmTypography.account)
                        .foregroundStyle(CalmColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var passwordSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            CalmSectionHeader("Verify master password")

            CalmTextField(
                title: "Password",
                text: $viewModel.passwordEntered,
                isSecure: true,
                titlePlacement: .external,
                accessibilityID: AccessibilityID.exportPassword,
                submitLabel: .go,
                onSubmit: {
                    if !viewModel.passwordEntered.isEmpty && !viewModel.isExporting {
                        viewModel.exportButtonAction()
                    }
                }
            )
            .focused($passwordFocused)
        }
    }

    private var submitSection: some View {
        VStack(spacing: 10) {
            Button {
                viewModel.exportButtonAction()
            } label: {
                if viewModel.isExporting {
                    ProgressView()
                        .tint(CalmColor.inkOnPrimary)
                } else {
                    Text("Confirm & Save")
                }
            }
            .buttonStyle(.calmPrimary(height: 52))
            .disabled(viewModel.passwordEntered.isEmpty || viewModel.isExporting)
            .accessibilityIdentifier(AccessibilityID.exportSubmit)
            .keyboardShortcut(.defaultAction)

            Text("The system Files dialog will open so you can choose where to store the backup.")
                .font(.caption)
                .foregroundStyle(CalmColor.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
        }
    }
}
