import SwiftUI

/// Pure, deterministic clock phase for a TOTP cycle ring and countdown pill.
struct CycleClockState: Equatable, Sendable {
    let remainingSeconds: Int
    let progress: Double
    let isExpiring: Bool

    static let expiringThreshold: Double = 5.0

    /// Aligned with OTP boundaries even when the inspector opens midway through
    /// a second. Independent schedules starting at .now can disagree for up to 1 s.
    static func schedule(smooth: Bool = false, paused: Bool = false, endingAt expiry: Date? = nil) -> PeriodicTimelineSchedule {
        if paused { return .periodic(from: .now, by: 60) }
        // TOTP expires on a whole second. HOTP copies and transfer sessions
        // expire a fixed duration after the tap, including its fractional part.
        let phase = expiry?.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) ?? 0
        return .periodic(from: Date(timeIntervalSinceReferenceDate: phase), by: smooth ? 1.0 / 30 : 1)
    }

    /// Evaluates the TOTP step state for `period` at `date`.
    /// - At exact step boundary (`t % period == 0`), `remainingSeconds == period` and `progress == 1.0`.
    /// - `isExpiring == true` strictly when `remaining <= 5.0` seconds.
    /// - Negative, non-finite timestamps or non-positive periods fail safely to zeros.
    static func evaluate(at date: Date, period: Int) -> CycleClockState {
        let seconds = date.timeIntervalSince1970
        guard period > 0, seconds >= 0, seconds.isFinite else {
            return CycleClockState(remainingSeconds: 0, progress: 0, isExpiring: false)
        }
        let step = Double(period)
        let elapsed = seconds.truncatingRemainder(dividingBy: step)
        let remaining = step - elapsed
        let clampedRemaining = min(max(remaining, 0), step)
        let wholeSeconds = min(max(Int(ceil(clampedRemaining)), 1), period)
        let progress = clampedRemaining / step
        let expiring = clampedRemaining <= expiringThreshold
        return CycleClockState(
            remainingSeconds: wholeSeconds,
            progress: progress,
            isExpiring: expiring
        )
    }
}

/// Compact capsule timer (`○ 18 s`) driven by an isolated `TimelineView` so parent lists never re-render at 30 fps.
struct LiveCyclePill: View {
    enum Size {
        case header
        case detail

        var ringDiameter: CGFloat {
            switch self {
            case .header: 18
            case .detail: 16
            }
        }

        var height: CGFloat {
            switch self {
            case .header: CalmLayout.cyclePillHeight
            case .detail: 32
            }
        }
    }

    let period: Int
    var size: Size = .header
    var paused: Bool = false

    @Environment(\.calmReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(CycleClockState.schedule(smooth: !reduceMotion, paused: paused)) { context in
            let state = CycleClockState.evaluate(at: context.date, period: period)
            pillContent(state: state)
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier(AccessibilityID.liveCyclePill)
                .accessibilityLabel(String(localized: "Time left"))
                .accessibilityValue(String(format: String(localized: "%d s"), state.remainingSeconds))
        }
    }

    private func pillContent(state: CycleClockState) -> some View {
        let strokeColor = state.isExpiring ? CalmColor.expiring : CalmColor.accent
        let trackColor = state.isExpiring ? CalmColor.expiring.opacity(0.22) : CalmColor.accentTrack
        let textColor = state.isExpiring ? CalmColor.expiring : CalmColor.ink
        let bgColor = state.isExpiring ? CalmColor.expiringSurface : CalmColor.surface
        let borderColor = state.isExpiring ? CalmColor.expiringBorder : CalmColor.surfaceBorder

        return HStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(trackColor, lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: state.progress)
                    .stroke(strokeColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: size.ringDiameter, height: size.ringDiameter)

            // Reserve the widest countdown so 10 → 9 and the cycle rollover do not
            // resize the adjacent title or push the toolbar controls sideways.
            ZStack(alignment: .trailing) {
                Text(String(format: String(localized: "%d s"), period)).hidden()
                Text(String(format: String(localized: "%d s"), state.remainingSeconds))
            }
            .font(CalmTypography.cyclePill)
            .foregroundStyle(textColor)
            .fixedSize()
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .frame(minHeight: size.height)
        .background(bgColor, in: Capsule())
        .overlay(Capsule().strokeBorder(borderColor, lineWidth: 1))
    }
}

/// Keep the same line height while the next OTP is unavailable. A nonbreaking
/// space measures the current Dynamic Type font without displaying a sample code.
struct UpcomingCodeLabel: View {
    private let value: String?
    private let isSteam: Bool

    init(_ code: AccountCurrentCode, hidden: Bool) {
        value = hidden ? nil : code.upcomingCode
        isSteam = code.steam
    }

    var body: some View {
        let text = CodeFormatter.upcomingDisplay(value, isSteam: isSteam)
        return Text(verbatim: text ?? "\u{00a0}")
            .font(CalmTypography.upcomingCode)
            .foregroundStyle(CalmColor.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .accessibilityIdentifier(AccessibilityID.codeNext)
            .accessibilityLabel(String(localized: "Next code"))
            .accessibilityValue(CodeFormatter.accessibilityValue(value))
            .accessibilityHidden(text == nil)
    }
}

#Preview("LiveCyclePill") {
    VStack(spacing: 16) {
        LiveCyclePill(period: 30, size: .header)
        LiveCyclePill(period: 30, size: .detail)
    }
    .padding()
    .background(CalmColor.canvas)
}
