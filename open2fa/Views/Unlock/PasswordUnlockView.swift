import SwiftUI

/// Master password unlock screen (`Col 11 · Password Error`) with honest inline error feedback.
struct PasswordUnlockView: View {
    @ObservedObject var vm: LoginViewModel
    let canUseBiometrics: Bool
    let inlineError: String?
    let onClearInlineError: () -> Void
    let onSwitchToBiometrics: () -> Void

    @FocusState private var passwordFocused: Bool

    private var biometricSymbol: String {
        vm.availableBiometricAuthImg.isEmpty ? "faceid" : vm.availableBiometricAuthImg
    }

    private var biometricDisplayName: String {
        switch vm.availableBiometricAuth {
        case "FaceID": return "Face ID"
        case "TouchID": return "Touch ID"
        case "OpticID": return "Optic ID"
        default: return vm.availableBiometricAuth
        }
    }

    private var titleText: String {
        vm.isLoadedFromCloud ? L10n.Cloud.passwordPrompt : L10n.Unlock.enterPassword
    }

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 14) {
                        VaultMarkView(size: 64)

                        Text(titleText)
                            .font(CalmTypography.pageTitle)
                            .foregroundStyle(CalmColor.ink)
                            .multilineTextAlignment(.center)

                        if vm.isLegacyVault {
                            Text(vm.needsChangedPassword ? L10n.Cloud.changedPasswordPrompt : L10n.Vault.upgradePrompt)
                                .font(.subheadline)
                                .foregroundStyle(CalmColor.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }

                    VStack(spacing: 16) {
                        CalmTextField(
                            title: L10n.Password.title,
                            text: $vm.enteredPassword,
                            isSecure: true,
                            errorMessage: inlineError,
                            accessibilityID: AccessibilityID.loginPassword,
                            errorAccessibilityID: AccessibilityID.loginInlineError,
                            submitLabel: .go,
                            onSubmit: submit
                        )
                        .focused($passwordFocused)
                        .onChange(of: vm.enteredPassword) { _, newValue in
                            if !newValue.isEmpty {
                                onClearInlineError()
                            }
                        }

                        if vm.isLoadedFromCloud && !vm.availableBiometricAuth.isEmpty {
                            CalmCard(contentPadding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
                                Toggle(isOn: $vm.isEnablelocalKeychain) {
                                    Label(
                                        L10n.Unlock.enable(biometricDisplayName),
                                        systemImage: biometricSymbol
                                    )
                                    .font(.body)
                                    .foregroundStyle(CalmColor.ink)
                                }
                                .tint(CalmColor.switchOn)
                                .accessibilityIdentifier(AccessibilityID.loginBiometricToggle)
                            }
                        }

                        if vm.isLoadedFromCloud {
                            Button(L10n.Cloud.otherRestoreMethod) { vm.cancelCloudRestore() }
                                .disabled(vm.isUnlocking)
                        }
                        Button(action: submit) {
                            if vm.isUnlocking {
                                ProgressView()
                                    .tint(CalmColor.inkOnPrimary)
                            } else {
                                Text(L10n.Common.unlock)
                            }
                        }
                        .buttonStyle(.calmPrimary(height: 52))
                        .disabled(vm.isDisableLoginButton)
                        .accessibilityIdentifier(AccessibilityID.loginSubmit)
                        .keyboardShortcut(.defaultAction)

                        if canUseBiometrics {
                            Button(action: onSwitchToBiometrics) {
                                HStack(spacing: 8) {
                                    Image(systemName: biometricSymbol)
                                        .font(.system(size: 17, weight: .medium))
                                    Text(L10n.Unlock.use(biometricDisplayName))
                                }
                            }
                            .buttonStyle(.calmGlassSecondary(height: 48))
                            .accessibilityIdentifier(AccessibilityID.loginBiometricRetry)
                        }
                    }
                }
                .frame(maxWidth: 440)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(CalmColor.canvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .autofocus($passwordFocused)
    }

    private func submit() {
        guard !vm.isDisableLoginButton else { return }
        vm.loginButtonAction()
    }
}
