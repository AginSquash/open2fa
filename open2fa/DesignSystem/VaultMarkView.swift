import SwiftUI

/// Vector Open2FA open-lock emblem matching FigCraft `Vault Hero Mark` (`#FF9247`).
struct VaultMarkView: View {
    var size: CGFloat = 80
    var showDecorativeRings: Bool = false

    private var cornerRadius: CGFloat {
        size * (24.0 / 84.0)
    }

    var body: some View {
        ZStack {
            if showDecorativeRings {
                Circle()
                    .stroke(CalmColor.ink.opacity(0.05), lineWidth: 1)
                    .frame(width: size * 2.05, height: size * 2.05)
                Circle()
                    .stroke(CalmColor.accent.opacity(0.14), style: StrokeStyle(lineWidth: 1.5, dash: [6, 6]))
                    .frame(width: size * 1.55, height: size * 1.55)
            }

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(CalmColor.brandOrange)
                .frame(width: size, height: size)
                .overlay {
                    OpenLockGlyph()
                        .frame(width: size, height: size)
                }
                .shadow(color: Color.black.opacity(0.14), radius: size * 0.2, x: 0, y: size * 0.12)
        }
        .accessibilityHidden(true)
    }
}

private struct OpenLockGlyph: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 84.0
            let strokeWidth = 4.99 * scale
            let white = GraphicsContext.Shading.color(.white)

            // Shackle arch + right stem
            let center = CGPoint(x: 42.0 * scale, y: 29.14 * scale)
            let midRadius = 11.545 * scale
            var shackle = Path()
            shackle.addArc(
                center: center,
                radius: midRadius,
                startAngle: .degrees(180),
                endAngle: .degrees(0),
                clockwise: false
            )
            shackle.addLine(to: CGPoint(x: center.x + midRadius, y: (29.14 + 8.53) * scale))
            context.stroke(shackle, with: white, style: StrokeStyle(lineWidth: strokeWidth, lineCap: .butt))

            // Lock body (inside stroke)
            let bodyOuter = CGRect(x: 19.69 * scale, y: 35.18 * scale, width: 44.62 * scale, height: 34.65 * scale)
            let bodyInset = bodyOuter.insetBy(dx: strokeWidth / 2.0, dy: strokeWidth / 2.0)
            let bodyRadius = max(0, 6.83 * scale - strokeWidth / 2.0)
            let bodyPath = Path(roundedRect: bodyInset, cornerRadius: bodyRadius, style: .continuous)
            context.stroke(bodyPath, with: white, style: StrokeStyle(lineWidth: strokeWidth))

            // Keyhole dot
            let keyhole = CGRect(x: 36.75 * scale, y: 47.25 * scale, width: 10.5 * scale, height: 10.5 * scale)
            context.fill(Path(ellipseIn: keyhole), with: white)
        }
    }
}

#Preview("VaultMark") {
    VStack(spacing: 32) {
        VaultMarkView(size: 84, showDecorativeRings: true)
        VaultMarkView(size: 56)
    }
    .padding(40)
    .background(CalmColor.canvas)
}
