import SwiftUI

/// Typography scale for Calm Vault. All digits and timers use tabular numerals.
enum CalmTypography {
    static let screenTitle: Font = .system(.title, weight: .bold)
    static let pageTitle: Font = .system(.title2, weight: .bold)
    static let cardTitle: Font = .system(.title3, weight: .semibold)
    static let sectionHeader: Font = .system(.footnote, weight: .semibold)

    static let gridCode: Font = .system(.title2, weight: .medium).monospacedDigit()
    static let rowCode: Font = .system(.title3, weight: .medium).monospacedDigit()
    static let upcomingCode: Font = .system(.caption, weight: .medium).monospacedDigit()

    static let issuer: Font = .system(.subheadline, weight: .semibold)
    static let account: Font = .system(.footnote, weight: .regular)
    static let copiedStatus: Font = .system(.subheadline, weight: .semibold)
    static let cyclePill: Font = .system(.footnote, weight: .semibold).monospacedDigit()
    static let toast: Font = .system(.footnote, weight: .medium).monospacedDigit()
    static let button: Font = .system(.body, weight: .semibold)
    static let chip: Font = .system(.subheadline, weight: .medium)
    static let searchField: Font = .system(.body, weight: .regular)
    static let monospaceSecret: Font = .system(.subheadline, design: .monospaced, weight: .medium)
}

private struct HeroCodeStyle: ViewModifier {
    let available: Bool
    @ScaledMetric(relativeTo: .largeTitle) var size: CGFloat = 40

    func body(content: Content) -> some View {
        content
            .font(available ? .system(size: size, weight: .medium).monospacedDigit() : .title3)
            // Keep eight digits on one line even on a narrow phone at AX5.
            .minimumScaleFactor(0.5)
            .lineLimit(1)
    }
}

extension View {
    func calmHeroCode(available: Bool = true) -> some View {
        modifier(HeroCodeStyle(available: available))
    }
}
