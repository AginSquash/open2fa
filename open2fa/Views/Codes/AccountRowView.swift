import SwiftUI

/// Single Calm Vault account row matching `Col 1 · Codes Light` and `Col 2 · Codes Dark`.
struct AccountRowView: View {
    let code: AccountCurrentCode
    let isCopied: Bool
    let paused: Bool
    let individualCountdown: Bool
    let onCopy: (AccountCurrentCode) -> Void
    let onAdvanceHOTP: (String) -> Void
    let onOpenDetails: (AccountCurrentCode) -> Void
    let onToggleFavorite: (AccountCurrentCode) -> Void
    let onEdit: (AccountCurrentCode) -> Void
    let onDelete: (AccountCurrentCode) -> Void

    @AppStorage(AppSettings.SettingsKeys.hideCodesUntilTap.rawValue) private var hideCodes = false
    @Environment(\.calmReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var revealed = false
    @State private var copyTick = 0

    private var canCopy: Bool { code.currentCode != nil }
    private var isMasked: Bool { hideCodes && !revealed }
    private var isExpiring: Bool {
        code.type == .TOTP && code.upcomingCode != nil
    }

    private var primaryTitle: String {
        code.issuer.isEmpty ? code.name : code.issuer
    }

    private var secondarySubtitle: String? {
        if code.type == .HOTP {
            if !code.issuer.isEmpty && !code.name.isEmpty {
                return "\(code.name) · HOTP #\(code.hotpCounter)"
            }
            return String(format: String(localized: "HOTP · counter %llu"), UInt64(code.hotpCounter))
        }
        return code.issuer.isEmpty ? nil : code.name
    }

    private var displayCode: String {
        CodeFormatter.display(code.currentCode, isSteam: code.steam, hidden: isMasked)
    }

    private var accessibilityName: String {
        code.issuer.isEmpty ? code.name : "\(code.issuer), \(code.name)"
    }

    private var codeAction: String {
        isMasked ? String(localized: "Show code") : String(localized: "Copy code")
    }

    var body: some View {
        HStack(spacing: CalmLayout.rowGap) {
            if dynamicTypeSize.isAccessibilitySize {
                accessibilityLayout
            } else {
                standardLayout
            }
        }
        .padding(.horizontal, CalmLayout.rowHorizontalPadding)
        .padding(.vertical, 12)
        .frame(minHeight: CalmLayout.rowMinHeight)
        .contentShape(Rectangle())
        .onChange(of: hideCodes) { revealed = false }
        .onDisappear { revealed = false }
        .sensoryFeedback(.success, trigger: copyTick)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.row(code.issuer, code.name))
    }

    private var standardLayout: some View {
        HStack(spacing: 0) {
            mainTappableRegion
            codeRegion(stacked: false)
        }
    }

    private var accessibilityLayout: some View {
        VStack(alignment: .leading, spacing: 8) {
            mainTappableRegion
            codeRegion(stacked: true)
        }
    }

    // Keep measuring the code under the confirmation. Removing the digits
    // would resize the row and shift other accounts during a rapid second tap.
    private func codeRegion(stacked: Bool) -> some View {
        HStack(spacing: stacked ? 8 : 0) {
            if code.type == .HOTP {
                hotpRefreshButton.padding(.leading, stacked ? 0 : 4)
            }
            // Treat both lines as a single 44pt target. VoiceOver has a
            // single action on the account, separate from HOTP advancement.
            codeColumn
                .padding(.leading, stacked || code.type == .HOTP ? 0 : 8)
                .frame(minHeight: CalmLayout.minTapTarget)
                .contentShape(Rectangle())
                .onTapGesture(perform: handleTap)
                .accessibilityElement(children: .combine)
                .accessibilityHidden(true)
        }
        // The confirmation may be wider than six digits. In the stacked
        // layout it can use the full row without competing with the name.
        .frame(maxWidth: stacked ? .infinity : nil, alignment: .leading)
        .opacity(isCopied ? 0 : 1)
        .allowsHitTesting(!isCopied)
        .accessibilityHidden(isCopied)
        .overlay(alignment: stacked ? .leading : .trailing) {
            if isCopied {
                copiedLabel
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: stacked ? .leading : .trailing)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: handleTap)
                    .accessibilityHidden(true)
            }
        }
    }

    private var mainTappableRegion: some View {
        HStack(spacing: CalmLayout.rowGap) {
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
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        .fixedSize(horizontal: false, vertical: true)

                    if code.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(CalmColor.accent)
                            .accessibilityHidden(true)
                    }
                }

                HStack(spacing: 6) {
                    if let secondarySubtitle, !secondarySubtitle.isEmpty {
                        Text(secondarySubtitle)
                            .font(CalmTypography.account)
                            .foregroundStyle(CalmColor.secondary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if individualCountdown && (code.type == .TOTP || code.steam) {
                        CustomPeriodBadge(period: code.period, paused: paused)
                    }
                }
            }

            Spacer(minLength: 4)
        }
        .frame(minHeight: CalmLayout.minTapTarget)
        .contentShape(Rectangle())
        .onTapGesture(perform: handleTap)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier(AccessibilityID.code(code.issuer, code.name))
        .accessibilityLabel(canCopy ? accessibilityName + ", " + codeAction : accessibilityName)
        .modifier(CodeAccessibilityValue(
            value: CodeFormatter.accessibilityValue(code.currentCode, hidden: isMasked),
            period: individualCountdown && (code.type == .TOTP || code.steam) ? code.period : nil,
            paused: paused
        ))
        .accessibilityAddTraits(canCopy ? .isButton : [])
        .accessibilityAction(named: Text(codeAction), handleTap)
        .accessibilityAction(named: Text("Details")) {
            onOpenDetails(code)
        }
        .accessibilityAction(named: Text(code.isFavorite ? "Unfavorite" : "Favorite")) {
            onToggleFavorite(code)
        }
        .accessibilityAction(named: Text("Edit")) {
            onEdit(code)
        }
        .accessibilityAction(named: Text("Delete")) {
            onDelete(code)
        }
    }

    private var copiedLabel: some View {
        Text("Copied")
            .font(CalmTypography.copiedStatus)
            .foregroundStyle(CalmColor.copied)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .transition(.opacity)
    }

    private var codeColumn: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(displayCode)
                .font(canCopy ? CalmTypography.rowCode : .footnote)
                .foregroundStyle(codeColor)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(reduceMotion ? nil : .snappy, value: code.currentCode)

            if code.type == .TOTP || code.steam {
                UpcomingCodeLabel(code, hidden: isMasked)
            }
        }
    }

    private var hotpRefreshButton: some View {
        Button {
            onAdvanceHOTP(code.id)
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(CalmColor.ink)
                .frame(width: CalmLayout.hotpButtonVisualSize, height: CalmLayout.hotpButtonVisualSize)
                .background(CalmColor.surfaceSubtle, in: Circle())
                .frame(width: CalmLayout.minTapTarget, height: CalmLayout.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -4)
        .accessibilityIdentifier(AccessibilityID.advanceHOTP)
        .accessibilityLabel(String(localized: "Next code"))
    }

    private var codeColor: Color {
        guard canCopy else { return CalmColor.secondary }
        return isExpiring ? CalmColor.expiring : CalmColor.ink
    }

    private func handleTap() {
        guard canCopy else { return }
        if hideCodes && !revealed {
            revealed = true
            return
        }
        performCopy()
    }

    private func performCopy() {
        copyTick += 1
        onCopy(code)
    }
}

/// The row combines its children into one accessible action. Keep its spoken
/// countdown current even between OTP changes without posting announcements.
private struct CodeAccessibilityValue: ViewModifier {
    let value: String
    let period: Int?
    let paused: Bool

    func body(content: Content) -> some View {
        if let period {
            TimelineView(CycleClockState.schedule(paused: paused)) { context in
                let seconds = CycleClockState.evaluate(at: context.date, period: period).remainingSeconds
                content.accessibilityValue(value + ", " + String(format: String(localized: "Time left — %d s"), seconds))
            }
        } else {
            content.accessibilityValue(value)
        }
    }
}

/// Remaining time when visible rows use different periods.
struct CustomPeriodBadge: View {
    let period: Int
    let paused: Bool

    var body: some View {
        TimelineView(CycleClockState.schedule(paused: paused)) { context in
            let state = CycleClockState.evaluate(at: context.date, period: period)
            Text(String(format: String(localized: "%d s"), state.remainingSeconds))
                .accessibilityIdentifier(AccessibilityID.rowCountdown)
                .accessibilityLabel(String(localized: "Time left"))
                .accessibilityValue(String(format: String(localized: "%d s"), state.remainingSeconds))
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(state.isExpiring ? CalmColor.expiring : CalmColor.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    state.isExpiring ? CalmColor.expiringSurface : CalmColor.surfaceSubtle,
                    in: Capsule()
                )
        }
    }
}
