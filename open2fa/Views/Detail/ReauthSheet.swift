import SwiftUI

/// Calm Vault password re-authentication sheet shown before revealing an account's secret key.
struct ReauthSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    let serviceID: String
    let onAuthorized: (SettingsModel.SecretAuthorization) -> Void

    @State private var enteredPassword = ""
    @State private var inlineError: String?
    @State private var isChecking = false
    @FocusState private var passwordFocused: Bool

    private var biometricsEnabled: Bool {
        app.canUseBiometricsForSecret
    }

    private var biometricSymbol: String {
        app.dependencies.biometrics.biometryType == .touchID ? "touchid" : "faceid"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                CalmColor.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 20) {
                        VaultMarkView(size: 56)
                            .padding(.top, 12)

                        VStack(spacing: 6) {
                            Text(L10n.Account.verifyIdentity)
                                .font(CalmTypography.cardTitle)
                                .foregroundStyle(CalmColor.ink)

                            Text(L10n.Account.revealPrompt)
                                .font(.subheadline)
                                .foregroundStyle(CalmColor.secondary)
                                .multilineTextAlignment(.center)
                        }

                        CalmTextField(
                            title: L10n.Password.title,
                            text: $enteredPassword,
                            isSecure: true,
                            errorMessage: inlineError,
                            accessibilityID: AccessibilityID.authPassword,
                            submitLabel: .go,
                            onSubmit: verifyPassword
                        )
                        .focused($passwordFocused)
                        .onChange(of: enteredPassword) { _, newValue in
                            if !newValue.isEmpty { inlineError = nil }
                        }

                        Button(action: verifyPassword) {
                            if isChecking {
                                ProgressView()
                                    .tint(CalmColor.inkOnPrimary)
                            } else {
                                Text(L10n.Common.unlock)
                            }
                        }
                        .buttonStyle(.calmPrimary)
                        .disabled(isChecking || enteredPassword.isEmpty)
                        .accessibilityIdentifier(AccessibilityID.authUnlock)
                        .keyboardShortcut(.defaultAction)

                        if biometricsEnabled {
                            Button(action: verifyBiometrics) {
                                Label(L10n.Account.useBiometrics, systemImage: biometricSymbol)
                            }
                            .buttonStyle(.calmGlassSecondary)
                            .disabled(isChecking)
                            .accessibilityIdentifier(AccessibilityID.authBiometric)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(L10n.Account.authentication)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.Common.close) { dismiss() }
                        .accessibilityIdentifier(AccessibilityID.authClose)
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .tint(CalmColor.ink)
        .autofocus($passwordFocused)
    }

    private func verifyPassword() {
        guard !isChecking, !enteredPassword.isEmpty else { return }
        isChecking = true
        inlineError = nil
        let password = enteredPassword
        Task { @MainActor in
            defer { isChecking = false }
            if let auth = try? await app.settings?.authorizeSecret(id: serviceID, password: password) {
                enteredPassword = ""
                onAuthorized(auth)
                dismiss()
            } else {
                enteredPassword = ""
                inlineError = L10n.Password.incorrect
            }
        }
    }

    private func verifyBiometrics() {
        guard biometricsEnabled, !isChecking else { return }
        isChecking = true
        inlineError = nil
        Task { @MainActor in
            defer { isChecking = false }
            if let auth = try? await app.authorizeSecretWithBiometrics(id: serviceID) {
                onAuthorized(auth)
                dismiss()
            }
        }
    }
}
