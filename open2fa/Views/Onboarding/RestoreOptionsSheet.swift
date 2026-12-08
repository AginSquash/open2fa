import SwiftUI

/// Native restore options sheet opened from `OnboardingWelcomeView` (`Col 12B · Onboarding Restore Sheet`).
struct RestoreOptionsSheet: View {
    @Environment(\.dismiss) private var dismiss

    let onRestoreFromCloud: () -> Void
    let onImportFromFile: () -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                CalmColor.canvas.ignoresSafeArea()

                VStack(spacing: 20) {
                    VStack(spacing: 10) {
                        VaultMarkView(size: 48)
                        Text("Restore your vault")
                            .font(CalmTypography.cardTitle)
                            .foregroundStyle(CalmColor.ink)
                        Text("Choose where to restore your existing Open2FA codes.")
                            .font(.subheadline)
                            .foregroundStyle(CalmColor.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 8)

                    CalmCard(contentPadding: EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)) {
                        optionRow(
                            icon: "icloud.and.arrow.down",
                            title: "Restore from iCloud",
                            subtitle: "Download your encrypted iCloud vault",
                            identifier: AccessibilityID.onboardingRestoreCloud
                        ) {
                            dismiss()
                            onRestoreFromCloud()
                        }

                        CalmDivider(leadingInset: 66, trailingInset: 16)

                        optionRow(
                            icon: "doc.badge.arrow.up",
                            title: "Import from file",
                            subtitle: "Restore from an encrypted .o2fa backup",
                            identifier: AccessibilityID.onboardingRestoreFile
                        ) {
                            dismiss()
                            onImportFromFile()
                        }
                    }

                    Spacer()
                }
                .padding(.horizontal, CalmLayout.screenHorizontalPadding)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .tint(CalmColor.ink)
    }

    private func optionRow(
        icon: String,
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(CalmColor.ink)
                    .frame(width: 38, height: 38)
                    .background(CalmColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(CalmTypography.issuer)
                        .foregroundStyle(CalmColor.ink)
                    Text(subtitle)
                        .font(CalmTypography.account)
                        .foregroundStyle(CalmColor.secondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CalmColor.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}
