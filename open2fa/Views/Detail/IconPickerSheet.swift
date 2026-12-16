import SwiftUI

/// Offline icon catalog picker for `EditAccountView` (`Col 15`).
struct IconPickerSheet: View {
    let issuer: String
    let name: String
    @Binding var selectedIcon: String?

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var filteredCatalog: [ServiceIconRegistry.Entry] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ServiceIconRegistry.catalog }
        return ServiceIconRegistry.catalog.filter { entry in
            entry.title.localizedStandardContains(trimmed)
                || entry.id.localizedStandardContains(trimmed)
                || entry.keywords.contains { $0.localizedStandardContains(trimmed) }
        }
    }

    private let columns = [
        GridItem(.adaptive(minimum: 76), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                CalmColor.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: CalmLayout.sectionSpacing) {
                        autoOptionCard

                        VStack(alignment: .leading, spacing: 10) {
                            CalmSectionHeader(L10n.Icons.title)

                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(filteredCatalog) { entry in
                                    iconTile(entry)
                                }
                            }
                        }
                    }
                    .padding(CalmLayout.screenHorizontalPadding)
                }
            }
            .navigationTitle(L10n.Icons.choose)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: Text(L10n.Icons.search))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.Common.done) { dismiss() }
                }
            }
        }
        .tint(CalmColor.ink)
    }

    private var autoOptionCard: some View {
        let isAuto = selectedIcon == nil
        return Button {
            selectedIcon = nil
            dismiss()
        } label: {
            HStack(spacing: 12) {
                ServiceBadgeView(issuer: issuer, name: name, customIcon: nil, style: .list)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.Icons.automatic)
                        .font(CalmTypography.issuer)
                        .foregroundStyle(CalmColor.ink)
                    Text(L10n.Icons.automaticHint)
                        .font(CalmTypography.account)
                        .foregroundStyle(CalmColor.secondary)
                }
                Spacer()
                if isAuto {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(CalmColor.ink)
                }
            }
            .padding(14)
            .background(CalmColor.surface, in: RoundedRectangle(cornerRadius: CalmLayout.cardCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CalmLayout.cardCornerRadius, style: .continuous)
                    .strokeBorder(isAuto ? CalmColor.ink : CalmColor.surfaceBorder, lineWidth: isAuto ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AccessibilityID.iconAutomatic)
        .accessibilityAddTraits(isAuto ? .isSelected : [])
    }

    private func iconTile(_ entry: ServiceIconRegistry.Entry) -> some View {
        let isSelected = selectedIcon?.lowercased() == entry.id.lowercased()
        return Button {
            selectedIcon = entry.id
            dismiss()
        } label: {
            VStack(spacing: 8) {
                Image(systemName: entry.symbolName)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(CalmColor.ink)
                    .frame(width: 44, height: 44)
                    .background(CalmColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                Text(entry.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(CalmColor.ink)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 6)
            .background(CalmColor.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isSelected ? CalmColor.ink : CalmColor.surfaceBorder, lineWidth: isSelected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AccessibilityID.icon(entry.id))
        .accessibilityLabel(entry.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
