import SwiftUI

extension EnvironmentValues {
    var calmReduceMotion: Bool {
        #if DEBUG
        if UITestLaunch.isActive, ProcessInfo.processInfo.arguments.contains("-uiReduceMotion") { return true }
        #endif
        return accessibilityReduceMotion
    }
}

/// Primary graphite capsule CTA (`#141416` Light / `#F5F5F7` Dark).
struct PrimaryCapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var height: CGFloat = CalmLayout.ctaHeight

    @Environment(\.calmReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(CalmTypography.button)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8)
            .foregroundStyle(CalmColor.inkOnPrimary)
            .frame(maxWidth: .infinity)
            .frame(minHeight: height)
            .padding(.horizontal, 20)
            // Fading the entire disabled button also fades the text into its
            // background. Change the fill and leave the label fully legible.
            .background(isEnabled ? CalmColor.ink : CalmColor.secondary, in: RoundedRectangle(cornerRadius: height / 2))
            .opacity(isEnabled && configuration.isPressed ? 0.85 : 1.0)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Secondary Liquid Glass capsule CTA.
struct SecondaryGlassButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var height: CGFloat = CalmLayout.ctaHeight
    var darkAppearance: Bool = false
    var horizontalPadding: CGFloat = 20

    @Environment(\.calmReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(CalmTypography.button)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8)
            .foregroundStyle(darkAppearance ? Color.white : CalmColor.ink)
            .frame(maxWidth: .infinity)
            .frame(minHeight: height)
            .padding(.horizontal, horizontalPadding)
            .contentShape(RoundedRectangle(cornerRadius: height / 2))
            .calmGlass(in: RoundedRectangle(cornerRadius: height / 2), interactive: true, darkAppearance: darkAppearance)
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1.0) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Compact circular Liquid Glass button (`44×44` header or `52×52` bottom dock).
struct CalmCircleGlassButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var size: CGFloat = CalmLayout.headerButtonSize
    var darkAppearance: Bool = false

    @Environment(\.calmReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(darkAppearance ? Color.white : CalmColor.ink)
            .frame(width: size, height: size)
            .contentShape(Circle())
            .calmGlassCircle(interactive: true, darkAppearance: darkAppearance)
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1.0) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Full-width destructive card button (`r=20`, red text on `CalmColor.surface`).
struct DestructiveCardButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    @Environment(\.calmReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(CalmTypography.button)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8)
            .foregroundStyle(CalmColor.expiring)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 52)
            .padding(.horizontal, 16)
            .background(CalmColor.surface, in: RoundedRectangle(cornerRadius: CalmLayout.cardCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CalmLayout.cardCornerRadius, style: .continuous)
                    .strokeBorder(CalmColor.surfaceBorder, lineWidth: 1)
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1.0) : 0.45)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PrimaryCapsuleButtonStyle {
    static var calmPrimary: PrimaryCapsuleButtonStyle { PrimaryCapsuleButtonStyle() }
    static func calmPrimary(height: CGFloat) -> PrimaryCapsuleButtonStyle {
        PrimaryCapsuleButtonStyle(height: height)
    }
}

extension ButtonStyle where Self == SecondaryGlassButtonStyle {
    static var calmGlassSecondary: SecondaryGlassButtonStyle { SecondaryGlassButtonStyle() }
    static func calmGlassSecondary(height: CGFloat = CalmLayout.ctaHeight, darkAppearance: Bool = false,
                                   horizontalPadding: CGFloat = 20) -> SecondaryGlassButtonStyle {
        SecondaryGlassButtonStyle(height: height, darkAppearance: darkAppearance, horizontalPadding: horizontalPadding)
    }
}

extension ButtonStyle where Self == CalmCircleGlassButtonStyle {
    static var calmCircleGlass: CalmCircleGlassButtonStyle { CalmCircleGlassButtonStyle() }
    static func calmCircleGlass(size: CGFloat, darkAppearance: Bool = false) -> CalmCircleGlassButtonStyle {
        CalmCircleGlassButtonStyle(size: size, darkAppearance: darkAppearance)
    }
}

extension ButtonStyle where Self == DestructiveCardButtonStyle {
    static var calmDestructiveCard: DestructiveCardButtonStyle { DestructiveCardButtonStyle() }
}
