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
                            isSelected: CodesListModel.matches(selectedTag, item.tag),
                            identifier: AccessibilityID.filterPill(item.tag)
                        ) {
                            if CodesListModel.matches(selectedTag, item.tag) {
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
                .padding(.vertical, 4)
                .frame(minHeight: CalmLayout.chipHeight)
                .background(isSelected ? CalmColor.ink : CalmColor.chipInactive, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(isSelected ? Color.clear : CalmColor.surfaceBorder, lineWidth: 1)
                )
                .frame(minHeight: CalmLayout.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
