import SwiftUI

/// Floating search field and add button at the bottom of the list.
struct BottomGlassDock: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Binding var query: String
    var isSearchFocused: FocusState<Bool>.Binding
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: CalmLayout.dockGap) {
            searchCapsule
            addButton
        }
        .padding(.horizontal, CalmLayout.screenHorizontalPadding)
        .padding(.top, 8)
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
        .background { dockSurface }
    }

    private var addButton: some View {
        Button(action: onAdd) {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(CalmColor.ink)
                .frame(width: CalmLayout.dockHeight, height: CalmLayout.dockHeight)
                .background { dockSurface }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AccessibilityID.listAdd)
        .accessibilityLabel(String(localized: "Add Account"))
    }

    private var dockSurface: some View {
        Capsule()
            .fill(reduceTransparency ? CalmColor.surface : CalmColor.glassTint)
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.36 : 0.14), radius: 8, y: 3)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(CalmColor.glassBorder, lineWidth: 1))
    }
}
