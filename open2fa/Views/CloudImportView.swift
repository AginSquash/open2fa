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

                        Text(L10n.Cloud.dataFound)
                            .font(CalmTypography.pageTitle)
                            .foregroundStyle(CalmColor.ink)
                    }
                    .padding(.top, 16)

                    CalmCard(contentPadding: EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)) {
                        Text(L10n.Cloud.restoreOptions)
                            .font(.subheadline)
                            .foregroundStyle(CalmColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(spacing: 10) {
                        Button(L10n.Cloud.restore, action: restoreAction)
                            .buttonStyle(.calmPrimary(height: 50))
                            .accessibilityIdentifier(AccessibilityID.cloudRestore)

                        Button(L10n.Cloud.disable, action: disableAction)
                            .buttonStyle(.calmGlassSecondary(height: 48))
                            .accessibilityIdentifier(AccessibilityID.cloudDisable)

                        Button {
                            isShowDeleteAlert = true
                        } label: {
                            if isWorking { ProgressView() } else { Text(L10n.Common.delete) }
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
        .alert(L10n.Cloud.confirmDeletion, isPresented: $isShowDeleteAlert) {
            Button(L10n.Common.cancel, role: .cancel) {}
            Button(L10n.Common.delete, role: .destructive, action: deleteAction)
        }
    }
}

#Preview {
    CloudImportView(isWorking: false, deleteAction: {}, restoreAction: {}, disableAction: {})
}
