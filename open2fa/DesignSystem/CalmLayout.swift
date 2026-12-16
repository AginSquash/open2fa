import CoreGraphics
import Foundation

/// Shared geometry, spacing, and corner radii for Calm Vault.
enum CalmLayout {
    /// Simulator tests exercise desktop SwiftUI and input paths on wide and
    /// narrow screens without controlling the user's Mac.
    static var usesDesktopLayout: Bool {
        #if targetEnvironment(macCatalyst)
        true
        #elseif DEBUG && targetEnvironment(simulator)
        UITestLaunch.isActive && ProcessInfo.processInfo.arguments.contains("-uiDesktopLayout")
        #else
        false
        #endif
    }

    static let screenHorizontalPadding: CGFloat = 16
    static let sectionSpacing: CGFloat = 16

    static let cardCornerRadius: CGFloat = 20
    static let heroCardCornerRadius: CGFloat = 24
    static let bannerCornerRadius: CGFloat = 16
    static let cardVerticalPadding: CGFloat = 4

    static let rowMinHeight: CGFloat = 66
    static let rowHorizontalPadding: CGFloat = 16
    static let rowGap: CGFloat = 12
    static let rowDividerLeadingInset: CGFloat = 68
    static let rowDividerTrailingInset: CGFloat = 16

    static let badgeSizeList: CGFloat = 38
    static let badgeRadiusList: CGFloat = 12
    static let badgeSizeHero: CGFloat = 52
    static let badgeRadiusHero: CGFloat = 16
    static let badgeSizeSheet: CGFloat = 38
    static let badgeRadiusSheet: CGFloat = 10

    static let cyclePillHeight: CGFloat = 36
    static let headerButtonSize: CGFloat = 44
    static let dockHeight: CGFloat = 52
    static let dockGap: CGFloat = 12
    static let ctaHeight: CGFloat = 50
    static let chipHeight: CGFloat = 32
    static let hotpButtonVisualSize: CGFloat = 28
    static let minTapTarget: CGFloat = 44
    static let toastCornerRadius: CGFloat = 19

    static let ipadSidebarWidth: CGFloat = 260
    static let macSidebarWidth: CGFloat = 212
    static let ipadCardMinHeight: CGFloat = 112
    static let ipadCardCornerRadius: CGFloat = 18
    static let macCardMinHeight: CGFloat = 68
    static let macCardCornerRadius: CGFloat = 16
    static let focusBorderWidth: CGFloat = 2
}
