import SwiftUI

/// Biometric vault unlock screen (`Col 3 · Unlock Face ID`).
struct UnlockView: View {
    let biometry: String
    let accountCount: Int
    let onRetry: () -> Void
    let onUsePassword: () -> Void

    private var biometricSymbol: String {
        biometry.lowercased()
    }

    private var biometricDisplayName: String {
        switch biometry {
        case "FaceID": return "Face ID"
        case "TouchID": return "Touch ID"
        case "OpticID": return "Optic ID"
        default: return biometry
        }
    }

    private var vaultBadgeText: String {
        if accountCount > 0 {
            return L10n.Unlock.accountCount(accountCount)
        }
        return L10n.Unlock.vault
    }

    private var unlockTitle: String {
        L10n.Unlock.unlockWith(biometricDisplayName)
    }

    private var vaultBadge: some View {
        let summary = vaultBadgeText
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.caption.weight(.semibold))
                Text(summary)
            }
            .fixedSize()

            // When the chip wraps, use the separator as a line break.
            Text(summary.replacingOccurrences(of: " · ", with: "\n"))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote.weight(.medium).monospacedDigit())
        .foregroundStyle(CalmColor.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(minHeight: 32)
        .background(CalmColor.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(CalmColor.surfaceBorder, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
        .accessibilityIdentifier(AccessibilityID.loginVaultBadge)
        .padding(.horizontal, CalmLayout.screenHorizontalPadding)
    }

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 0) {
                        Spacer()

                        VStack(spacing: 16) {
                            VaultMarkView(size: 80)

                            Text(L10n.Common.appName)
                                .font(CalmTypography.screenTitle)
                                .foregroundStyle(CalmColor.ink)

                            vaultBadge
                        }

                        Spacer()

                        VStack(spacing: 12) {
                            Button(action: onRetry) {
                                HStack(spacing: 10) {
                                    Image(systemName: biometricSymbol)
                                        .font(.system(size: 19, weight: .medium))
                                    ViewThatFits(in: .horizontal) {
                                        Text(unlockTitle).fixedSize()
                                        Text(biometricDisplayName)
                                    }
                                }
                            }
                            .buttonStyle(.calmPrimary(height: 52))
                            .accessibilityLabel(unlockTitle)
                            .accessibilityIdentifier(AccessibilityID.loginBiometricRetry)

                            Button(L10n.Unlock.enterPassword, action: onUsePassword)
                                .buttonStyle(.calmGlassSecondary(height: 50))
                                .accessibilityIdentifier(AccessibilityID.loginSwitchToPassword)
                        }
                        .frame(maxWidth: 440)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 28)
                    }
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}
