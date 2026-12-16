import SwiftUI

/// Floating dark capsule toast showing clipboard copy confirmation and live TTL countdown.
struct CalmToastView: View {
    @Environment(\.calmReduceMotion) private var reduceMotion
    let expiresAt: Date?

    var body: some View {
        ZStack(alignment: .bottom) {
            // Reserve the localized height even when the countdown is hidden.
            // The editor allows up to 300 seconds. A stable scroll inset keeps
            // the last account visible and stationary during the transition.
            capsule(remaining: 300).hidden().accessibilityHidden(true)
            if let expiresAt {
                TimelineView(CycleClockState.schedule(endingAt: expiresAt)) { context in
                    capsule(remaining: Int(ceil(expiresAt.timeIntervalSince(context.date))))
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(AccessibilityID.copiedToast)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .allowsHitTesting(false)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.82), value: expiresAt != nil)
    }

    private func capsule(remaining: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color(red: 50.0 / 255.0, green: 215.0 / 255.0, blue: 109.0 / 255.0))
            Text(remaining > 0
                 ? String(format: String(localized: "Copied · clears in %d s"), remaining)
                 : String(localized: "Copied"))
                .font(CalmTypography.toast)
                .foregroundStyle(.white)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(minHeight: 38)
        .background(
            CalmColor.toastBackground,
            in: RoundedRectangle(cornerRadius: CalmLayout.toastCornerRadius, style: .continuous)
        )
        .shadow(color: .black.opacity(0.18), radius: 14, x: 0, y: 6)
    }
}

#Preview("CalmToastView") {
    CalmToastView(expiresAt: Date().addingTimeInterval(18))
        .padding()
        .background(CalmColor.canvas)
}
