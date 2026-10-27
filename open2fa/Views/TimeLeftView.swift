//
//  TimeLeftView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 18.08.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI

/// Ring showing the time left in the current TOTP step. Driven by the wall clock on every frame,
/// so it moves continuously and can never drift from the codes.
struct TimeLeftView: View {
    let period: Int
    var paused: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func progress(at date: Date) -> Double {
        let p = Double(max(period, 1))
        return (p - date.timeIntervalSince1970.truncatingRemainder(dividingBy: p)) / p
    }

    /// Orange fading to red over the last third of the step.
    private func color(for progress: Double) -> Color {
        let t = min(max((progress - 0.1) / 0.25, 0), 1)
        return Color(hue: 0.08 * t, saturation: 0.9, brightness: 1)
    }

    var body: some View {
            TimelineView(.periodic(from: .now, by: reduceMotion ? 1 : 1.0 / 30.0)) { context in
            let value = progress(at: context.date)
            let secondsLeft = value * Double(period)
            let pulse = (reduceMotion || secondsLeft > 5) ? 1.0 : 0.8 + 0.2 * sin(context.date.timeIntervalSinceReferenceDate * 6)

            ZStack {
                Circle()
                    .stroke(lineWidth: 5.0)
                    .opacity(0.3)
                    .foregroundColor(Color.secondary)

                Circle()
                    .trim(from: 0, to: value)
                    .stroke(color(for: value), style: StrokeStyle(lineWidth: 5.0, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .opacity(pulse)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Time left")
    }
}

struct TimeLeftView_Previews: PreviewProvider {
    static var previews: some View {
        TimeLeftView(period: 30)
            .frame(width: 30, height: 30, alignment: .center)
            .previewLayout(.fixed(width: 40, height: 40))
    }
}
