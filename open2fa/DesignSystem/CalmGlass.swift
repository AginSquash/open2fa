import SwiftUI

/// Adaptive Liquid Glass surface:
/// - iOS 26+: native `.glassEffect(...)`
/// - iOS 17–18 / Mac Catalyst 17–18: `.ultraThinMaterial` + adaptive tint + hairline border + soft shadow
/// - `accessibilityReduceTransparency == true`: opaque `CalmColor.surface` + crisp border
struct CalmGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let darkAppearance: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(darkAppearance ? Color(red: 0.14, green: 0.14, blue: 0.17) : CalmColor.surface, in: shape)
                .overlay(shape.strokeBorder(darkAppearance ? Color.white.opacity(0.18) : CalmColor.surfaceBorder, lineWidth: 1))
        } else if #available(iOS 26, *) {
            content.glassEffect(
                interactive ? .regular.interactive() : .regular,
                in: shape
            )
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .background(darkAppearance ? Color.black.opacity(0.45) : CalmColor.glassTint, in: shape)
                .overlay(shape.strokeBorder(darkAppearance ? Color.white.opacity(0.16) : CalmColor.glassBorder, lineWidth: 0.75))
                .shadow(color: .black.opacity(0.06), radius: 10, x: 0, y: 3)
        }
    }
}

extension View {
    func calmGlass<S: InsettableShape>(in shape: S, interactive: Bool = false, darkAppearance: Bool = false) -> some View {
        modifier(CalmGlassModifier(shape: shape, interactive: interactive, darkAppearance: darkAppearance))
    }

    func calmGlassCapsule(interactive: Bool = false, darkAppearance: Bool = false) -> some View {
        calmGlass(in: Capsule(), interactive: interactive, darkAppearance: darkAppearance)
    }

    func calmGlassCircle(interactive: Bool = false, darkAppearance: Bool = false) -> some View {
        calmGlass(in: Circle(), interactive: interactive, darkAppearance: darkAppearance)
    }
}

/// Groups adjacent glass surfaces in a native `GlassEffectContainer` on iOS 26+,
/// falling back to a transparent container on iOS 17–18.
struct CalmGlassContainer<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = CalmLayout.dockGap, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

/// Soft gradient backdrop beneath floating bottom controls so scrolled rows fade cleanly.
struct CalmScrollEdgeFade: View {
    var height: CGFloat = 96

    var body: some View {
        LinearGradient(
            colors: [
                CalmColor.canvas.opacity(0),
                CalmColor.canvas.opacity(0.88),
                CalmColor.canvas
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
