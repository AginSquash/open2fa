import SwiftUI

/// Typography scale for Calm Vault. All digits and timers use tabular numerals.
enum CalmTypography {
    static let screenTitle: Font = .system(.title, weight: .bold)
    static let pageTitle: Font = .system(.title2, weight: .bold)
    static let cardTitle: Font = .system(.title3, weight: .semibold)
    static let sectionHeader: Font = .system(.footnote, weight: .semibold)

    static let heroCode: Font = .system(size: 40, weight: .medium, design: .default).monospacedDigit()
    static let gridCode: Font = .system(size: 22, weight: .medium, design: .default).monospacedDigit()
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
