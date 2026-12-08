import SwiftUI

/// Horizontal scrollable tag filter chips (`All` + unique tags from `CodesListModel`).
/// Automatically hidden when no accounts have tags.
struct FilterPillsBar: View {
    let tags: [(tag: String, count: Int)]
    @Binding var selectedTag: String?

    var body: some View {
        if !tags.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(
                        title: String(localized: "All"),
                        isSelected: selectedTag == nil,
                        identifier: AccessibilityID.filterAll
                    ) {
                        selectedTag = nil
                    }

                    ForEach(tags, id: \.tag) { item in
                        chip(
                            title: item.tag,
                            isSelected: selectedTag?.localizedCaseInsensitiveCompare(item.tag) == .orderedSame,
                            identifier: AccessibilityID.filterPill(item.tag)
                        ) {
                            if selectedTag?.localizedCaseInsensitiveCompare(item.tag) == .orderedSame {
                                selectedTag = nil
                            } else {
                                selectedTag = item.tag
                            }
                        }
                    }
                }
                .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                .padding(.vertical, 2)
            }
        }
    }

    private func chip(
        title: String,
        isSelected: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(CalmTypography.chip)
                .foregroundStyle(isSelected ? CalmColor.inkOnPrimary : CalmColor.ink)
                .padding(.horizontal, 16)
                .frame(height: CalmLayout.chipHeight)
                .background(isSelected ? CalmColor.ink : CalmColor.chipInactive, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(isSelected ? Color.clear : CalmColor.surfaceBorder, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
