import SwiftUI

/// Monochrome service icon or monogram slot (`38×38 r=12` in lists, `52×52 r=16` in hero cards).
/// Morphs smoothly into a green checkmark badge when `isCopied == true`.
struct ServiceBadgeView: View {
    enum Style {
        case list
        case hero
        case sheet

        var size: CGFloat {
            switch self {
            case .list: CalmLayout.badgeSizeList
            case .hero: CalmLayout.badgeSizeHero
            case .sheet: CalmLayout.badgeSizeSheet
            }
        }

        var cornerRadius: CGFloat {
            switch self {
            case .list: CalmLayout.badgeRadiusList
            case .hero: CalmLayout.badgeRadiusHero
            case .sheet: CalmLayout.badgeRadiusSheet
            }
        }

        var symbolFontSize: CGFloat {
            switch self {
            case .list: 17
            case .hero: 23
            case .sheet: 17
            }
        }

        var monogramFontSize: CGFloat {
            switch self {
            case .list: 13
            case .hero: 18
            case .sheet: 13
            }
        }
    }

    let issuer: String
    var name: String = ""
    var customIcon: String? = nil
    var style: Style = .list
    var isCopied: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var badge: ServiceIconRegistry.ResolvedBadge {
        ServiceIconRegistry.resolve(customIcon: customIcon, issuer: issuer, name: name)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                .fill(isCopied ? CalmColor.copiedSurface : CalmColor.surfaceSubtle)

            if isCopied {
                Image(systemName: "checkmark")
                    .font(.system(size: style.symbolFontSize, weight: .bold))
                    .foregroundStyle(CalmColor.copied)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
            } else {
                badgeContent
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .frame(width: style.size, height: style.size)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.28, dampingFraction: 0.78), value: isCopied)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var badgeContent: some View {
        switch badge {
        case .symbol(let symbolName):
            Image(systemName: symbolName)
                .font(.system(size: style.symbolFontSize, weight: .medium))
                .foregroundStyle(CalmColor.ink)
        case .monogram(let letters):
            Text(letters)
                .font(.system(size: style.monogramFontSize, weight: .semibold, design: .rounded))
                .foregroundStyle(CalmColor.ink)
                .minimumScaleFactor(0.75)
                .lineLimit(1)
        }
    }
}

#Preview("ServiceBadgeView") {
    HStack(spacing: 12) {
        ServiceBadgeView(issuer: "GitHub", name: "alice")
        ServiceBadgeView(issuer: "Proton", name: "me@pm.me")
        ServiceBadgeView(issuer: "Custom App", name: "user")
        ServiceBadgeView(issuer: "GitHub", name: "alice", isCopied: true)
        ServiceBadgeView(issuer: "GitHub", name: "alice", style: .hero)
    }
    .padding()
    .background(CalmColor.surface)
}
