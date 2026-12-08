import SwiftUI

/// Rounded surface container (`r=20` default, `r=24` for hero cards) with hairline dark-mode border.
struct CalmCard<Content: View>: View {
    var cornerRadius: CGFloat = CalmLayout.cardCornerRadius
    var contentPadding: EdgeInsets = EdgeInsets(
        top: CalmLayout.cardVerticalPadding,
        leading: 0,
        bottom: CalmLayout.cardVerticalPadding,
        trailing: 0
    )
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .padding(contentPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            CalmColor.surface,
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(CalmColor.surfaceBorder, lineWidth: 1)
        )
    }
}

/// Hairline 1px separator inside `CalmCard`.
struct CalmDivider: View {
    var leadingInset: CGFloat = CalmLayout.rowDividerTrailingInset
    var trailingInset: CGFloat = CalmLayout.rowDividerTrailingInset
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle()
            .fill(CalmColor.divider)
            .frame(height: 1.0 / max(displayScale, 1.0))
            .padding(.leading, leadingInset)
            .padding(.trailing, trailingInset)
            .accessibilityHidden(true)
    }
}

/// Quiet section label positioned above a `CalmCard`.
struct CalmSectionHeader: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(CalmTypography.sectionHeader)
            .foregroundStyle(CalmColor.secondary)
            .textCase(nil)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}
