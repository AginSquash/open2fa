import SwiftUI

/// Biometric vault unlock screen (`Col 3 · Unlock Face ID`).
struct UnlockView: View {
    @ObservedObject var vm: LoginViewModel
    let onUsePassword: () -> Void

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

    private var vaultBadgeText: String {
        if vm.lockedAccountCount > 0 {
            return String(format: String(localized: "%d accounts · AES-256"), vm.lockedAccountCount)
        }
        return String(localized: "Vault · AES-256")
    }

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                VStack(spacing: 16) {
                    VaultMarkView(size: 80)

                    Text("Open2FA")
                        .font(CalmTypography.screenTitle)
                        .foregroundStyle(CalmColor.ink)

                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CalmColor.secondary)
                        Text(vaultBadgeText)
                            .font(.footnote.weight(.medium).monospacedDigit())
                            .foregroundStyle(CalmColor.secondary)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(CalmColor.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(CalmColor.surfaceBorder, lineWidth: 1))
                }

                Spacer()

                VStack(spacing: 12) {
                    Button {
                        vm.tryBiometricAuth()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: biometricSymbol)
                                .font(.system(size: 19, weight: .medium))
                            Text(String(format: String(localized: "Unlock with %@"), biometricDisplayName))
                        }
                    }
                    .buttonStyle(.calmPrimary(height: 52))
                    .accessibilityIdentifier(AccessibilityID.loginBiometricRetry)

                    Button("Enter password", action: onUsePassword)
                        .buttonStyle(.calmGlassSecondary(height: 50))
                        .accessibilityIdentifier(AccessibilityID.loginSwitchToPassword)
                }
                .frame(maxWidth: 440)
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}
