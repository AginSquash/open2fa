import SwiftUI

/// Adaptive color palette for the Calm Vault design system (60 / 30 / 10 rule).
enum CalmColor {
    static let canvas = Color("CalmCanvas")
    static let sidebar = Color("CalmSidebar")
    static let surface = Color("CalmSurface")
    static let surfaceSubtle = Color("CalmSurfaceSubtle")
    static let surfaceBorder = Color("CalmSurfaceBorder")
    static let divider = Color("CalmDivider")

    static let ink = Color("CalmInk")
    static let inkOnPrimary = Color("CalmInkOnPrimary")
    static let secondary = Color("CalmSecondary")

    static let accent = Color("CalmAccent")
    static let accentTrack = Color("CalmAccentTrack")
    static let brandOrange = Color("CalmBrandOrange")

    // The system switch thumb stays white in both appearances.
    static let switchOn = Color("CalmSwitchOn")

    static let copied = Color("CalmCopied")
    static let copiedSurface = Color("CalmCopiedSurface")

    static let expiring = Color("CalmExpiring")
    static let expiringSurface = Color("CalmExpiringSurface")
    static let expiringBorder = Color("CalmExpiringBorder")

    static let glassTint = Color("CalmGlassTint")
    static let glassBorder = Color("CalmGlassBorder")

    static let toastBackground = Color("CalmToastBackground")
    static let chipInactive = Color("CalmChipInactive")
}
