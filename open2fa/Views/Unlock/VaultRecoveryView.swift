import SwiftUI

/// Calm Vault recovery screen when an existing vault cannot be opened.
struct VaultRecoveryView: View {
    let onRetry: () -> Void

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 24) {
                        Spacer()

                        CalmCard(
                            cornerRadius: CalmLayout.heroCardCornerRadius,
                            contentPadding: EdgeInsets(top: 32, leading: 24, bottom: 28, trailing: 24)
                        ) {
                            VStack(spacing: 16) {
                                Image(systemName: "lock.trianglebadge.exclamationmark")
                                    .font(.system(size: 40, weight: .medium))
                                    .foregroundStyle(CalmColor.expiring)
                                    .frame(width: 72, height: 72)
                                    .background(CalmColor.expiringSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                                Text(L10n.Vault.recoveryTitle)
                                    .font(CalmTypography.cardTitle)
                                    .foregroundStyle(CalmColor.ink)
                                    .multilineTextAlignment(.center)

                                Text(L10n.Vault.recoveryMessage)
                                    .font(.subheadline)
                                    .foregroundStyle(CalmColor.secondary)
                                    .multilineTextAlignment(.center)

                                Button(L10n.Common.retry, action: onRetry)
                                    .buttonStyle(.calmPrimary)
                                    .padding(.top, 8)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .frame(maxWidth: 480)
                        .padding(.horizontal, CalmLayout.screenHorizontalPadding)

                        Spacer()
                    }
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.loginRecovery)
    }
}
