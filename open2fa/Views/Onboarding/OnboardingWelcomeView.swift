import SwiftUI

/// Step 1 of onboarding (`Col 12 · Onboarding Welcome`).
struct OnboardingWelcomeView: View {
    let onCreateVault: () -> Void
    let onRestore: () -> Void

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 24) {
                        VStack(spacing: 16) {
                            VaultMarkView(size: 84, showDecorativeRings: true)
                                .padding(.top, 28)

                            VStack(spacing: 6) {
                                Text("Open2FA")
                                    .font(CalmTypography.screenTitle)
                                    .foregroundStyle(CalmColor.ink)

                                Text("Simple, private vault for your 2FA codes")
                                    .font(.subheadline)
                                    .foregroundStyle(CalmColor.secondary)
                                    .multilineTextAlignment(.center)
                            }
                        }

                        CalmCard(contentPadding: EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)) {
                            principleRow(
                                icon: "lock.shield",
                                title: "AES-256 encryption",
                                subtitle: "Your keys stay encrypted on device and in transit"
                            )
                            CalmDivider(leadingInset: 66, trailingInset: 16)
                            principleRow(
                                icon: "chevron.left.forwardslash.chevron.right",
                                title: "Open source",
                                subtitle: "Transparent cryptography with zero tracking"
                            )
                            CalmDivider(leadingInset: 66, trailingInset: 16)
                            principleRow(
                                icon: "icloud",
                                title: "iCloud & portability",
                                subtitle: "Optional encrypted sync and .o2fa backups"
                            )
                        }
                    }
                    .frame(maxWidth: 480)
                    .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                    .padding(.bottom, 20)
                    .frame(maxWidth: .infinity)
                }

                VStack(spacing: 12) {
                    Button("Create new vault", action: onCreateVault)
                        .buttonStyle(.calmPrimary(height: 52))
                        .accessibilityIdentifier(AccessibilityID.onboardingCreate)

                    Button("Already used Open2FA? Restore", action: onRestore)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CalmColor.secondary)
                        .frame(minHeight: 44)
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(AccessibilityID.onboardingRestore)
                }
                .frame(maxWidth: 440)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 20)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func principleRow(icon: String, title: LocalizedStringKey, subtitle: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(CalmColor.ink)
                .frame(width: 38, height: 38)
                .background(CalmColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(CalmTypography.issuer)
                    .foregroundStyle(CalmColor.ink)
                Text(subtitle)
                    .font(CalmTypography.account)
                    .foregroundStyle(CalmColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
