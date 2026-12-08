import SwiftUI

/// Step 3 of onboarding: biometrics & iCloud sync configuration + vault creation.
struct OnboardingSetupStepView: View {
    @ObservedObject var vm: LoginViewModel
    let onBack: () -> Void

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

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                OnboardingStepHeader(currentStep: 3, totalSteps: 3, onBack: onBack)

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Protection & Sync")
                                .font(CalmTypography.pageTitle)
                                .foregroundStyle(CalmColor.ink)

                            Text("Choose how you want to unlock and back up your vault. You can change these anytime in Settings.")
                                .font(.subheadline)
                                .foregroundStyle(CalmColor.secondary)
                        }
                        .padding(.top, 4)

                        CalmCard(contentPadding: EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)) {
                            if !vm.availableBiometricAuth.isEmpty {
                                HStack(spacing: 12) {
                                    Image(systemName: biometricSymbol)
                                        .font(.system(size: 18, weight: .medium))
                                        .foregroundStyle(CalmColor.ink)
                                        .frame(width: 38, height: 38)
                                        .background(CalmColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                    Toggle(isOn: $vm.isEnablelocalKeychain) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(String(format: String(localized: "Enable %@"), biometricDisplayName))
                                                .font(CalmTypography.issuer)
                                                .foregroundStyle(CalmColor.ink)
                                            Text("Unlock quickly without typing your password")
                                                .font(CalmTypography.account)
                                                .foregroundStyle(CalmColor.secondary)
                                        }
                                    }
                                    .tint(CalmColor.ink)
                                    .accessibilityIdentifier(AccessibilityID.loginBiometricToggle)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)

                                CalmDivider(leadingInset: 66, trailingInset: 16)
                            }

                            HStack(spacing: 12) {
                                Image(systemName: "icloud")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(CalmColor.ink)
                                    .frame(width: 38, height: 38)
                                    .background(CalmColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                Toggle(isOn: $vm.isEnableCloudSync) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("iCloud sync")
                                            .font(CalmTypography.issuer)
                                            .foregroundStyle(CalmColor.ink)
                                        Text("Keep encrypted codes synced across your Apple devices")
                                            .font(CalmTypography.account)
                                            .foregroundStyle(CalmColor.secondary)
                                    }
                                }
                                .tint(CalmColor.ink)
                                .disabled(!vm.cloudSyncAvailable)
                                .accessibilityIdentifier(AccessibilityID.loginCloudToggle)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        }
                    }
                    .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                    .padding(.bottom, 24)
                }

                VStack(spacing: 10) {
                    Button {
                        vm.loginButtonAction()
                    } label: {
                        if vm.isUnlocking {
                            ProgressView()
                                .tint(CalmColor.inkOnPrimary)
                        } else {
                            Text("Create vault")
                        }
                    }
                    .buttonStyle(.calmPrimary(height: 52))
                    .disabled(vm.isDisableLoginButton)
                    .accessibilityIdentifier(AccessibilityID.loginSubmit)
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}
