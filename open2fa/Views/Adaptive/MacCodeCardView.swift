import SwiftUI

/// Compact 2-column horizontal grid card for Mac Catalyst (`Col 19 · Mac Catalyst Main`, `minHeight: 68`, `r=16`, `inside 2pt` focus border).
struct MacCodeCardView: View {
    let code: AccountCurrentCode
    let isSelected: Bool
    let isCopied: Bool
    let individualCountdown: Bool
    let paused: Bool
    let onSelectAndCopy: () -> Void
    let onInspect: () -> Void
    let onAdvanceHOTP: () -> Void

    @Environment(\.calmReduceMotion) private var reduceMotion
    @AppStorage(AppSettings.SettingsKeys.hideCodesUntilTap.rawValue) private var hideCodes = false
    @State private var revealed = false
    @State private var isHovered = false

    private var isMasked: Bool { hideCodes && !revealed }
    private var isExpiring: Bool { code.type == .TOTP && code.upcomingCode != nil }
    private var primaryTitle: String { code.issuer.isEmpty ? code.name : code.issuer }
    private var displayCode: String { CodeFormatter.display(code.currentCode, isSteam: code.steam, hidden: isMasked) }

    private func activateCode() {
        guard code.currentCode != nil else { return }
        if isMasked { revealed = true } else { onSelectAndCopy() }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CalmLayout.macCardCornerRadius, style: .continuous)

        HStack(spacing: 12) {
            ServiceBadgeView(
                issuer: code.issuer,
                name: code.name,
                customIcon: code.icon,
                style: .list,
                isCopied: isCopied
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(primaryTitle)
                        .font(CalmTypography.issuer)
                        .foregroundStyle(CalmColor.ink)
                        .lineLimit(1)
                    if code.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(CalmColor.accent)
                    }
                }

                if individualCountdown && (code.type == .TOTP || code.steam) {
                    CustomPeriodBadge(period: code.period, paused: paused)
                }
                if !code.issuer.isEmpty {
                    Text(code.name)
                        .font(CalmTypography.account)
                        .foregroundStyle(CalmColor.secondary)
                        .lineLimit(1)
                } else if code.type == .HOTP {
                    Text("HOTP · #\(code.hotpCounter)")
                        .font(CalmTypography.account)
                        .foregroundStyle(CalmColor.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                codeControls

                // Reserving this slot keeps the digits under the pointer
                // when the inspector affordance appears on hover or selection.
                if isHovered || isSelected {
                    Button(action: onInspect) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(CalmColor.ink)
                            .frame(width: 28, height: 28)
                            .background(CalmColor.surfaceSubtle, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Details"))
                } else {
                    Color.clear.frame(width: 28, height: 28)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(minHeight: CalmLayout.macCardMinHeight)
        .background(CalmColor.surface, in: shape)
        .overlay(
            shape.strokeBorder(
                isSelected ? CalmColor.ink : CalmColor.surfaceBorder,
                lineWidth: isSelected ? CalmLayout.focusBorderWidth : 1
            )
        )
        .contentShape(shape)
        .onHover { isHovered = $0 }
        .onTapGesture { activateCode() }
        .onDisappear { revealed = false }
        .onChange(of: hideCodes) { revealed = false }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.row(code.issuer, code.name))
    }

    private var codeControls: some View {
        HStack(spacing: 8) {
            if code.type == .HOTP {
                Button(action: onAdvanceHOTP) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CalmColor.ink)
                        .frame(width: CalmLayout.hotpButtonVisualSize, height: CalmLayout.hotpButtonVisualSize)
                        .background(CalmColor.surfaceSubtle, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.advanceHOTP)
                .accessibilityLabel(String(localized: "Next code"))
            }

            VStack(alignment: .trailing, spacing: 2) {
                Text(displayCode)
                    .font(CalmTypography.rowCode)
                    .foregroundStyle(code.currentCode == nil ? CalmColor.secondary : (isExpiring ? CalmColor.expiring : CalmColor.ink))
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .accessibilityIdentifier(AccessibilityID.code(code.issuer, code.name))
                    .accessibilityLabel(isMasked ? String(localized: "Show code") : String(localized: "Copy code"))
                    .accessibilityValue(CodeFormatter.accessibilityValue(code.currentCode, hidden: isMasked))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { activateCode() }

                if code.type == .TOTP || code.steam {
                    UpcomingCodeLabel(code, hidden: isMasked)
                }
            }
        }
        .opacity(isCopied ? 0 : 1)
        .accessibilityHidden(isCopied)
        .allowsHitTesting(!isCopied)
        .overlay(alignment: .trailing) {
            if isCopied {
                Text("Copied")
                    .font(CalmTypography.copiedStatus)
                    .foregroundStyle(CalmColor.copied)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }
}
