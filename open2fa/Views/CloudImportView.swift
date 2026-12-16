//
//  CloudImportView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 30.04.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI

struct CloudImportView: View {
    let isWorking: Bool
    let deleteAction: () -> Void
    let restoreAction: () -> Void
    let disableAction: () -> Void

    @State private var isShowDeleteAlert = false

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 20) {
                    VStack(spacing: 12) {
                        Image(systemName: "icloud.and.arrow.down")
                            .font(.system(size: 32, weight: .medium))
                            .foregroundStyle(CalmColor.ink)
                            .frame(width: 64, height: 64)
                            .background(CalmColor.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(CalmColor.surfaceBorder, lineWidth: 1)
                            )

                        Text("iCloud data found")
                            .font(CalmTypography.pageTitle)
                            .foregroundStyle(CalmColor.ink)
                    }
                    .padding(.top, 16)

                    CalmCard(contentPadding: EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)) {
                        Text("Open2FA data has been found in iCloud.\nYou can:\n - Delete them and start from scratch.\n - Restore the data from iCloud & enable sync\n - Disable iCloud sync on this device.")
                            .font(.subheadline)
                            .foregroundStyle(CalmColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(spacing: 10) {
                        Button("Restore", action: restoreAction)
                            .buttonStyle(.calmPrimary(height: 50))
                            .accessibilityIdentifier(AccessibilityID.cloudRestore)

                        Button("Disable iCloud", action: disableAction)
                            .buttonStyle(.calmGlassSecondary(height: 48))
                            .accessibilityIdentifier(AccessibilityID.cloudDisable)

                        Button {
                            isShowDeleteAlert = true
                        } label: {
                            if isWorking { ProgressView() } else { Text("Delete") }
                        }
                        .buttonStyle(.calmDestructiveCard)
                        .accessibilityIdentifier(AccessibilityID.cloudDelete)
                    }
                    .disabled(isWorking)
                }
                .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                .padding(.bottom, 24)
            }
        }
        .interactiveDismissDisabled()
        .alert("Are you sure?\nThis action is irreversible", isPresented: $isShowDeleteAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive, action: deleteAction)
        }
    }
}

#Preview {
    CloudImportView(isWorking: false, deleteAction: {}, restoreAction: {}, disableAction: {})
}
