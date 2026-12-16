import SwiftUI

/// Sidebar navigation for iPadOS (`260 pt`) and Mac Catalyst (`212 pt`).
struct WorkspaceSidebarView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppModel.self) private var app

    let width: CGFloat
    let onOpenSettings: () -> Void

    private var isAllSelected: Bool {
        !app.codes.showFavoritesOnly && app.codes.selectedTag == nil
    }

    private var isPinnedSelected: Bool {
        app.codes.showFavoritesOnly && app.codes.selectedTag == nil
    }

    private var syncSummary: String {
        app.settings?.syncStatusText ?? L10n.Cloud.syncOff
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                VaultMarkView(size: 28)
                Text(L10n.Common.appName)
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .foregroundStyle(CalmColor.ink)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    sidebarRow(
                        icon: "square.grid.2x2",
                        iconColor: isAllSelected ? CalmColor.inkOnPrimary : CalmColor.ink,
                        title: L10n.Workspace.allAccounts,
                        count: app.codes.codes.count,
                        isSelected: isAllSelected,
                        identifier: AccessibilityID.sidebarAll
                    ) {
                        app.codes.showFavoritesOnly = false
                        app.codes.selectedTag = nil
                    }

                    sidebarRow(
                        icon: "star.fill",
                        iconColor: isPinnedSelected ? CalmColor.inkOnPrimary : CalmColor.accent,
                        title: L10n.Workspace.pinned,
                        count: app.codes.favoritesCount,
                        isSelected: isPinnedSelected,
                        identifier: AccessibilityID.sidebarPinned
                    ) {
                        app.codes.showFavoritesOnly = true
                        app.codes.selectedTag = nil
                    }

                    if !app.codes.availableTags.isEmpty {
                        Text(L10n.Account.tags)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CalmColor.secondary)
                            .padding(.horizontal, 12)
                            .padding(.top, 16)
                            .padding(.bottom, 4)

                        ForEach(app.codes.availableTags, id: \.tag) { item in
                            let selected = CodesListModel.matches(app.codes.selectedTag, item.tag)
                            sidebarRow(
                                icon: "tag",
                                iconColor: selected ? CalmColor.inkOnPrimary : CalmColor.secondary,
                                title: item.tag,
                                count: item.count,
                                isSelected: selected,
                                identifier: AccessibilityID.sidebarTag(item.tag)
                            ) {
                                app.codes.showFavoritesOnly = false
                                app.codes.selectedTag = item.tag
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
            }

            Spacer(minLength: 8)

            CalmDivider(leadingInset: 14, trailingInset: 14)

            VStack(alignment: .leading, spacing: 8) {
                Button(action: onOpenSettings) {
                    HStack(spacing: 10) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(CalmColor.ink)
                        Text(L10n.Settings.title)
                            .fixedSize(horizontal: false, vertical: true)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(CalmColor.ink)
                        Spacer()
                        if !typeSize.isAccessibilitySize {
                            Text(verbatim: VaultSettingsShortcut.label)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(CalmColor.secondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.listPreferences)

                HStack(spacing: 6) {
                    Image(systemName: app.settings?.isConnected == true ? "icloud" : "icloud.slash")
                        .font(.caption2)
                        .foregroundStyle(CalmColor.secondary)
                    Text(syncSummary)
                        .font(.caption2)
                        .foregroundStyle(CalmColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 12)
        }
        .frame(width: width)
        .background(CalmColor.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(CalmColor.divider)
                .frame(width: 1)
        }
    }

    private func sidebarRow(
        icon: String,
        iconColor: Color,
        title: String,
        count: Int,
        isSelected: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            let row = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 10))
            row {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(iconColor)
                        .frame(width: 18)
                }

                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? CalmColor.inkOnPrimary : CalmColor.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }

                Text(count, format: .number)
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(isSelected ? CalmColor.inkOnPrimary.opacity(0.75) : CalmColor.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            .background(
                isSelected ? CalmColor.ink : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
