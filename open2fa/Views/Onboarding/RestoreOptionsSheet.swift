import SwiftUI

/// Native restore options sheet opened from `OnboardingWelcomeView` (`Col 12B · Onboarding Restore Sheet`).
struct RestoreOptionsSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Environment(\.dynamicTypeSize) private var typeSize
    let onRestoreFromCloud: () -> Void
    let onImportFromFile: () -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                CalmColor.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 20) {
                        VStack(spacing: 10) {
                            VaultMarkView(size: 48)
                            Text(L10n.Onboarding.restoreTitle)
                                .font(CalmTypography.cardTitle)
                                .foregroundStyle(CalmColor.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.center)
                            Text(L10n.Onboarding.restoreHint)
                                .font(.subheadline)
                                .foregroundStyle(CalmColor.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.top, 8)

                        CalmCard(contentPadding: EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)) {
                            optionRow(
                                icon: "icloud.and.arrow.down",
                                title: L10n.Cloud.restoreFromCloud,
                                subtitle: L10n.Onboarding.cloudHint,
                                identifier: AccessibilityID.onboardingRestoreCloud
                            ) {
                                dismiss()
                                onRestoreFromCloud()
                            }

                            CalmDivider(leadingInset: typeSize.isAccessibilitySize ? 16 : 66, trailingInset: 16)

                            optionRow(
                                icon: "doc.badge.arrow.up",
                                title: L10n.Onboarding.importFile,
                                subtitle: L10n.Onboarding.fileHint,
                                identifier: AccessibilityID.onboardingRestoreFile
                            ) {
                                dismiss()
                                onImportFromFile()
                            }
                        }
                    }
                    .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                    .padding(.bottom, 24)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.Common.close) { dismiss() }
                }
            }
        }
        .tint(CalmColor.ink)
    }

    private func optionRow(
        icon: String,
        title: String,
        subtitle: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(CalmColor.ink)
                        .frame(width: 38, height: 38)
                        .background(CalmColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(CalmTypography.issuer)
                        .foregroundStyle(CalmColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle)
                        .font(CalmTypography.account)
                        .foregroundStyle(CalmColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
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
