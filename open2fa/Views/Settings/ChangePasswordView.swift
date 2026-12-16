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
        return String(localized: "Passwords don't match")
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
                        CalmSectionHeader("Current password")
                        CalmTextField(
                            title: "Current password",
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
                        CalmSectionHeader("New password")
                        CalmTextField(
                            title: "New password",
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
                            title: "Confirm new password",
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
                            Text("Change password")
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
        .navigationTitle("Change password")
        .navigationBarTitleDisplayMode(.inline)
        .tint(CalmColor.ink)
        .autofocus($field, .current)
        .alert("Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) { errorMessage = nil }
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
                errorMessage = String(localized: "Unexpected error")
            }
            working = false
        }
    }
}
