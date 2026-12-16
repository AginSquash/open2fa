import SwiftUI

/// Scrolls with the accounts, keeping the workspace header and its controls accessible.
struct VaultBannersView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let cloudWarning: String?
    let conflictCount: Int
    let showBackupReminder: Bool
    let undecryptableCount: Int
    let onOpenCloudSettings: () -> Void
    let onReviewConflicts: () -> Void
    let onDismissBackup: () -> Void
    let onOpenBackup: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if let cloudWarning {
                cloudBanner(action: onOpenCloudSettings) {
                    Label {
                        Text(cloudWarning)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    } icon: {
                        Image(systemName: "icloud.slash")
                            .foregroundStyle(CalmColor.expiring)
                    }
                }
                .accessibilityIdentifier(AccessibilityID.cloudStatus)
            }
            if conflictCount > 0 {
                cloudBanner(action: onReviewConflicts) {
                    CloudConflictLabel(count: conflictCount)
                }
                .accessibilityIdentifier(AccessibilityID.cloudReview)
            }
            if undecryptableCount > 0 { undecryptableBanner }
            if showBackupReminder { backupBanner }
        }
        .padding(.horizontal, CalmLayout.screenHorizontalPadding)
    }

    private func cloudBanner(action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                label()
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CalmColor.ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CalmColor.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: CalmLayout.minTapTarget)
            .background(CalmColor.expiringSurface, in: RoundedRectangle(cornerRadius: CalmLayout.bannerCornerRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var backupBanner: some View {
        // A stacked reminder can fill a small phone down to the dock and
        // hide the first code. Keep the text at the user's chosen size.
        let compact = typeSize.isAccessibilitySize
        return HStack(spacing: 12) {
            if !compact {
                Image(systemName: "externaldrive.badge.icloud")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(CalmColor.accent)
                    .frame(width: 34, height: 34)
                    .background(CalmColor.accentTrack, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
            }

            Button(action: onOpenBackup) {
                Text(compact ? L10n.Settings.backup : L10n.Codes.backupReminder)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(CalmColor.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: CalmLayout.minTapTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.Codes.backupReminder)
            .accessibilityIdentifier(AccessibilityID.listBackup)

            Button(action: onDismissBackup) {
                Group {
                    if compact {
                        Image(systemName: "xmark")
                            .font(.system(size: 17, weight: .semibold))
                            .frame(width: 36, height: 36)
                    } else {
                        Text(L10n.Common.dismiss)
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 10)
                            .frame(minHeight: 32)
                    }
                }
                .foregroundStyle(CalmColor.secondary)
                .background(CalmColor.surfaceSubtle, in: Capsule())
                .frame(minWidth: CalmLayout.minTapTarget, minHeight: CalmLayout.minTapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.Common.dismiss)
            .accessibilityIdentifier(AccessibilityID.listBackupDismiss)
        }
        .padding(12)
        .background(CalmColor.surface, in: RoundedRectangle(cornerRadius: CalmLayout.bannerCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CalmLayout.bannerCornerRadius, style: .continuous)
                .strokeBorder(CalmColor.surfaceBorder, lineWidth: 1)
        )
    }

    private var undecryptableBanner: some View {
        let message = L10n.Vault.unreadableRecords(undecryptableCount)
        return HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(CalmColor.expiring)
                .frame(width: 34, height: 34)
                .background(CalmColor.expiringSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)

            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(CalmColor.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier(AccessibilityID.listUndecryptable)
        }
        .padding(12)
        .background(CalmColor.surface, in: RoundedRectangle(cornerRadius: CalmLayout.bannerCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CalmLayout.bannerCornerRadius, style: .continuous)
                .strokeBorder(CalmColor.expiringBorder, lineWidth: 1)
        )
    }
}

struct VaultFilterReset: View {
    @Environment(AppModel.self) private var app
    let noMatches: Bool
    var compactSearch = false

    var body: some View {
        VStack(spacing: 8) {
            if noMatches {
                Group {
                    if compactSearch {
                        Text(L10n.Codes.noMatches)
                    } else {
                        Label(L10n.Codes.noMatchingAccounts, systemImage: "magnifyingglass")
                    }
                }
                .font(compactSearch ? .subheadline.weight(.semibold) : .headline)
                .foregroundStyle(CalmColor.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }
            // When the query is the only filter, the focused field already
            // has a clear button directly above the keyboard.
            if !compactSearch || app.codes.selectedTag != nil || app.codes.showFavoritesOnly {
                Button {
                    app.codes.resetFilters()
                } label: {
                    Text(L10n.Codes.resetFilters)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: CalmLayout.minTapTarget)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier(AccessibilityID.resetFilters)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
