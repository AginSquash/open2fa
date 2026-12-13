import SwiftUI

/// Calm Vault styled status banners for backup reminders and undecryptable vault records.
struct VaultBannersView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let showBackupReminder: Bool
    let undecryptableCount: Int
    let onDismissBackup: () -> Void
    let onOpenBackup: () -> Void

    var body: some View {
        if showBackupReminder || undecryptableCount > 0 {
            VStack(spacing: 10) {
                if undecryptableCount > 0 {
                    undecryptableBanner
                }
                if showBackupReminder {
                    backupBanner
                }
            }
            .padding(.horizontal, CalmLayout.screenHorizontalPadding)
        }
    }

    private var backupBanner: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Image(systemName: "externaldrive.badge.icloud")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(CalmColor.accent)
                .frame(width: 34, height: 34)
                .background(CalmColor.accentTrack, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)

            Text("Export a backup. iCloud sync is off.")
                .font(.footnote.weight(.medium))
                .foregroundStyle(CalmColor.ink)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: onOpenBackup)
                .accessibilityIdentifier(AccessibilityID.listBackup)

            Button("Dismiss", action: onDismissBackup)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CalmColor.secondary)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(CalmColor.surfaceSubtle, in: Capsule())
                .buttonStyle(.plain)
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
        let message = String(
            format: String(localized: "%d records could not be opened. They may belong to another vault or a newer version of the app."),
            undecryptableCount
        )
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

    var body: some View {
        VStack(spacing: 8) {
            if noMatches {
                Label("No matching accounts", systemImage: "magnifyingglass")
                    .font(.headline)
                    .foregroundStyle(CalmColor.ink)
            }
            Button("Reset filters") { app.codes.resetFilters() }
                .frame(minHeight: 44)
                .accessibilityIdentifier(AccessibilityID.resetFilters)
        }
        .frame(maxWidth: .infinity)
    }
}
