import SwiftUI

/// Adaptive account card for the iPad workspace.
struct IPadCodeCardView: View {
    let code: AccountCurrentCode
    let isSelected: Bool
    let isCopied: Bool
    let individualCountdown: Bool
    let paused: Bool
    let onSelectAndCopy: () -> Void
    let onInspect: () -> Void
    let onAdvanceHOTP: () -> Void

    @AppStorage(AppSettings.SettingsKeys.hideCodesUntilTap.rawValue) private var hideCodes = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var revealed = false

    private var isMasked: Bool { hideCodes && !revealed }
    private var isExpiring: Bool { code.type == .TOTP && code.upcomingCode != nil }
    private var primaryTitle: String { code.issuer.isEmpty ? code.name : code.issuer }
    private var displayCode: String { CodeFormatter.display(code.currentCode, isSteam: code.steam, hidden: isMasked) }
    private var upcomingText: String? { CodeFormatter.upcomingDisplay(code.upcomingCode, isSteam: code.steam, hidden: isMasked) }

    private func activateCode() {
        guard code.currentCode != nil else { return }
        if isMasked { revealed = true } else { onSelectAndCopy() }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CalmLayout.ipadCardCornerRadius, style: .continuous)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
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
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                            .fixedSize(horizontal: false, vertical: true)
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
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if code.type == .HOTP {
                        Text("HOTP · #\(code.hotpCounter)")
                            .font(CalmTypography.account)
                            .foregroundStyle(CalmColor.secondary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 4)

                Button(action: onInspect) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CalmColor.secondary)
                        .frame(width: 28, height: 28)
                        .background(CalmColor.surfaceSubtle, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Details"))
            }

            let codeLayout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: 8))
            codeLayout {
                if isCopied {
                    Text("Copied")
                        .font(CalmTypography.copiedStatus)
                        .foregroundStyle(CalmColor.copied)
                } else {
                    Text(displayCode)
                        .font(typeSize.isAccessibilitySize ? CalmTypography.rowCode : CalmTypography.gridCode)
                        .foregroundStyle(code.currentCode == nil ? CalmColor.secondary : (isExpiring ? CalmColor.expiring : CalmColor.ink))
                        .minimumScaleFactor(0.75)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                        .accessibilityLabel(isMasked ? String(localized: "Show code") : String(localized: "Copy code"))
                        .accessibilityValue(CodeFormatter.accessibilityValue(code.currentCode, hidden: isMasked))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { activateCode() }

                    if let upcomingText {
                        Text(upcomingText)
                            .font(CalmTypography.upcomingCode)
                            .foregroundStyle(CalmColor.secondary)
                            .lineLimit(1)
                    }
                }

                if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }

                if code.type == .HOTP && !isCopied {
                    Button(action: onAdvanceHOTP) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(CalmColor.ink)
                            .frame(width: CalmLayout.hotpButtonVisualSize, height: CalmLayout.hotpButtonVisualSize)
                            .background(CalmColor.surfaceSubtle, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Next code"))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: CalmLayout.ipadCardMinHeight, alignment: .topLeading)
        .background(CalmColor.surface, in: shape)
        .overlay(
            shape.strokeBorder(
                isSelected ? CalmColor.ink : CalmColor.surfaceBorder,
                lineWidth: isSelected ? CalmLayout.focusBorderWidth : 1
            )
        )
        .contentShape(shape)
        .onTapGesture { activateCode() }
        .onDisappear { revealed = false }
        .onChange(of: hideCodes) { revealed = false }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.row(code.issuer, code.name))
    }
}
