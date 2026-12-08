import SwiftUI

/// Floating dark capsule toast showing clipboard copy confirmation and live TTL countdown.
struct CalmToastView: View {
    let expiresAt: Date
    var messagePrefix: String? = nil

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            let remaining = max(1, Int(ceil(expiresAt.timeIntervalSince(context.date))))
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color(red: 50.0 / 255.0, green: 215.0 / 255.0, blue: 109.0 / 255.0))
                if let messagePrefix {
                    Text(messagePrefix)
                        .font(CalmTypography.toast)
                        .foregroundStyle(.white)
                } else {
                    Text(String(format: String(localized: "Copied · clears in %d s"), remaining))
                        .font(CalmTypography.toast)
                        .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background(
                CalmColor.toastBackground,
                in: RoundedRectangle(cornerRadius: CalmLayout.toastCornerRadius, style: .continuous)
            )
            .shadow(color: .black.opacity(0.18), radius: 14, x: 0, y: 6)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.copiedToast)
    }
}

#Preview("CalmToastView") {
    CalmToastView(expiresAt: Date().addingTimeInterval(18))
        .padding()
        .background(CalmColor.canvas)
}
