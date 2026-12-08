import SwiftUI

/// Floating Liquid Glass bottom dock containing the search capsule and circular `+` button.
struct BottomGlassDock: View {
    @Binding var query: String
    var isSearchFocused: FocusState<Bool>.Binding
    let onAdd: () -> Void

    var body: some View {
        CalmGlassContainer(spacing: CalmLayout.dockGap) {
            HStack(spacing: CalmLayout.dockGap) {
                searchCapsule
                addButton
            }
        }
        .padding(.horizontal, CalmLayout.screenHorizontalPadding)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var searchCapsule: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(CalmColor.secondary)
                .accessibilityHidden(true)

            TextField(String(localized: "Search accounts"), text: $query)
                .font(CalmTypography.searchField)
                .foregroundStyle(CalmColor.ink)
                .focused(isSearchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier(AccessibilityID.dockSearch)
                .accessibilityAddTraits(.isSearchField)

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(CalmColor.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear search"))
            }
        }
        .padding(.horizontal, 16)
        .frame(height: CalmLayout.dockHeight)
        .calmGlassCapsule(interactive: true)
    }

    private var addButton: some View {
        Button(action: onAdd) {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .semibold))
        }
        .buttonStyle(.calmCircleGlass(size: CalmLayout.dockHeight))
        .accessibilityIdentifier(AccessibilityID.listAdd)
        .accessibilityLabel(String(localized: "Add Account"))
    }
}
