//
//  TimeoutSettingsView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 03.06.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI

struct TimeoutSettingsView: View {
    @AppStorage(AppSettings.SettingsKeys.lockTimeout.rawValue) var lockTimeout: Double = 60.0

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    CalmSectionHeader("Session timeout")

                    CalmCard(contentPadding: EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)) {
                        let items = AppSettings.possibleLockTimeout
                        ForEach(Array(items.enumerated()), id: \.element) { index, time in
                            Button {
                                lockTimeout = time
                            } label: {
                                HStack {
                                    Text(Self.label(for: time))
                                        .font(.body)
                                        .foregroundStyle(CalmColor.ink)
                                    Spacer()
                                    if time == lockTimeout {
                                        Image(systemName: "checkmark")
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(CalmColor.ink)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 13)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(time == lockTimeout ? .isSelected : [])
                            .accessibilityIdentifier(AccessibilityID.timeout(Int(time)))

                            if index < items.count - 1 {
                                CalmDivider(leadingInset: 16, trailingInset: 16)
                            }
                        }
                    }
                }
                .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
        }
        .navigationTitle("Session timeout")
        .navigationBarTitleDisplayMode(.inline)
        .tint(CalmColor.ink)
    }

    static func label(for time: Double) -> String {
        if time == 0.0 {
            return String(localized: "Immediately")
        }
        if time >= 60 {
            return String(format: String(localized: "%lld min."), Int64(time / 60))
        }
        return String(format: String(localized: "%lld sec."), Int64(time))
    }
}

#Preview {
    NavigationStack {
        TimeoutSettingsView()
    }
}
