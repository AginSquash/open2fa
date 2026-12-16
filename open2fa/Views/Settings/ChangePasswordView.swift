import SwiftUI

/// Calm Vault master password change screen reusing `PasswordChecklistCard`.
struct ChangePasswordView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var current = ""
    @State private var newPassword = ""
    @State private var confirm = ""
    @State private var errorMessage: String?
    @State private var working = false

    @FocusState private var field: Field?
    private enum Field { case current, new, confirm }

    private var mismatchError: String? {
        guard !confirm.isEmpty, !VaultCryptography.passwordsMatch(newPassword, confirm) else { return nil }
        return L10n.Password.mismatch
    }

    private var canSubmit: Bool {
        !(working || current.isEmpty || !VaultCryptography.passwordsMatch(newPassword, confirm) || PasswordPolicy.rejectionReason(newPassword) != nil)
    }

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        CalmSectionHeader(L10n.Password.current)
                        CalmTextField(
                            title: L10n.Password.current,
                            text: $current,
                            isSecure: true,
                            titlePlacement: .external,
                            accessibilityID: AccessibilityID.changeCurrent,
                            submitLabel: .next,
                            onSubmit: { field = .new }
                        )
                        .focused($field, equals: .current)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        CalmSectionHeader(L10n.Password.newPassword)
                        CalmTextField(
                            title: L10n.Password.newPassword,
                            text: $newPassword,
                            isSecure: true,
                            titlePlacement: .external,
                            accessibilityID: AccessibilityID.changeNew,
                            submitLabel: .next,
                            onSubmit: { field = .confirm }
                        )
                        .focused($field, equals: .new)

                        PasswordChecklistCard(password: newPassword)

                        CalmTextField(
                            title: L10n.Password.confirmNew,
                            text: $confirm,
                            isSecure: true,
                            errorMessage: mismatchError,
                            accessibilityID: AccessibilityID.changeConfirm,
                            submitLabel: .go,
                            onSubmit: { if canSubmit { submit() } }
                        )
                        .focused($field, equals: .confirm)
                    }

                    Button(action: submit) {
                        if working {
                            ProgressView()
                                .tint(CalmColor.inkOnPrimary)
                        } else {
                            Text(L10n.Password.change)
                        }
                    }
                    .buttonStyle(.calmPrimary(height: 52))
                    .disabled(!canSubmit)
                    .accessibilityIdentifier(AccessibilityID.changeSubmit)
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, 4)
                }
                .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle(L10n.Password.change)
        .navigationBarTitleDisplayMode(.inline)
        .tint(CalmColor.ink)
        .autofocus($field, .current)
        .alert(L10n.Common.error, isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button(L10n.Common.ok, role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func submit() {
        guard !working else { return }
        working = true
        let currentPassword = current
        let replacement = newPassword
        Task { @MainActor in
            do {
                try await app.settings?.changePassword(current: currentPassword, newPassword: replacement)
                dismiss()
            } catch let error as VaultUnlockError {
                errorMessage = error.userFacingMessage
            } catch {
                errorMessage = L10n.Common.unexpectedError
            }
            working = false
        }
    }
}
