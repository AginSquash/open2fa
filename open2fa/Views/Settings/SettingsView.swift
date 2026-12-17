import SwiftUI

/// Calm Vault Settings screen (`Col 9 · Settings`).
/// AutoFill / Widget toggles are intentionally omitted (deferred to Stage 9 per Section 2.2).
struct SettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let settings = app.settings {
            SettingsContentView(settings: settings)
        }
    }
}

private struct SettingsContentView: View {
    @AppStorage(AppSettings.SettingsKeys.lockTimeout.rawValue) private var lockTimeout: Double = 60.0
    @AppStorage("cloudSync") private var cloudEnabled = false
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var settings: SettingsModel

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleShortVersionString"] as? String) ?? ""
    }

    var body: some View {
        let pendingOperation = settings.pendingOperation
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    securitySection(pendingCloudChange: pendingOperation != nil)
                    syncAndBackupSection(pendingOperation: pendingOperation)
                    aboutSection
                }
                .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
        }
        .navigationTitle(L10n.Settings.title)
        .navigationBarTitleDisplayMode(.inline)
        .tint(CalmColor.ink)
        .alert(L10n.Cloud.vaultExists, isPresented: $settings.showCloudChoiceAlert) {
            Button(L10n.Common.cancel, role: .cancel) {}
            if settings.cloudMergeAllowed {
                Button(L10n.Cloud.merge) { settings.mergeWithCloud() }
            } else {
                Button(L10n.Cloud.restoreFromCloud) { settings.explainRestore() }
            }
            Button(L10n.Cloud.replace, role: .destructive) { settings.showReplaceCloudConfirm = true }
        } message: {
            Text(
                settings.cloudMergeAllowed
                    ? L10n.Cloud.mergeExplanation
                    : L10n.Cloud.differentKey
            )
        }
        .alert(L10n.Cloud.passwordPrompt, isPresented: $settings.showCloudPassword) {
            SecureField(L10n.Password.title, text: $settings.cloudPassword)
            Button(L10n.Common.cancel, role: .cancel) { settings.cloudPassword = "" }
            Button(L10n.Cloud.connect) { settings.mergeWithCloud() }
        }
        .alert(L10n.Cloud.confirmReplace, isPresented: $settings.showReplaceCloudConfirm) {
            Button(L10n.Common.cancel, role: .cancel) {}
            Button(L10n.Cloud.replace, role: .destructive) { settings.replaceCloudAndEnable() }
        } message: {
            Text(L10n.Cloud.deletionWarning)
        }
        .alert(L10n.Cloud.confirmDelete, isPresented: $settings.showDeleteCloudConfirm) {
            Button(L10n.Common.cancel, role: .cancel) {}
            Button(L10n.Cloud.deleteFromCloud, role: .destructive, action: settings.deleteRemoteData)
        } message: {
            Text(L10n.Cloud.deletionWarning)
        }
        .alert(
            L10n.Common.error,
            isPresented: Binding(
                get: { settings.cloudErrorMessage != nil },
                set: { if !$0 { settings.cloudErrorMessage = nil } }
            )
        ) {
            Button(L10n.Common.ok, role: .cancel) { settings.cloudErrorMessage = nil }
        } message: {
            Text(settings.cloudErrorMessage ?? "")
        }
    }

    private func securitySection(pendingCloudChange: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CalmSectionHeader(L10n.Settings.security)

            CalmCard(contentPadding: EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)) {
                Toggle(isOn: $settings.isEnableLocalKeychain) {
                    rowIconLabel(icon: "faceid", title: L10n.Settings.enableBiometrics)
                }
                .tint(CalmColor.switchOn)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .onChange(of: settings.isEnableLocalKeychain) { _, value in
                    settings.onChangeLocalKeychain(value)
                }
                .disabled(!settings.isEnableLocalKeychain && app.dependencies.biometrics.biometryType == .none)
                .accessibilityIdentifier(AccessibilityID.prefsBiometric)

                if let error = settings.keychainError {
                    Text(error)
                        .accessibilityIdentifier(AccessibilityID.prefsBiometricError)
                        .font(.footnote)
                        .foregroundStyle(CalmColor.expiring)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                }

                CalmDivider(leadingInset: 60, trailingInset: 16)

                NavigationLink(destination: TimeoutSettingsView()) {
                    navigationRow(icon: "timer", title: L10n.Timeout.title, detail: TimeoutSettingsView.label(for: lockTimeout))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.prefsTimeout)

                CalmDivider(leadingInset: 60, trailingInset: 16)

                Toggle(
                    isOn: Binding(
                        get: { settings.hideCodesUntilTap },
                        set: { settings.setHideCodes($0) }
                    )
                ) {
                    rowIconLabel(icon: "eye.slash", title: L10n.Settings.hideCodes)
                }
                .tint(CalmColor.switchOn)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .accessibilityIdentifier(AccessibilityID.prefsHide)

                CalmDivider(leadingInset: 60, trailingInset: 16)

                NavigationLink(destination: ChangePasswordView()) {
                    navigationRow(icon: "key.fill", title: L10n.Password.change, detail: nil)
                }
                .buttonStyle(.plain)
                .disabled(pendingCloudChange || settings.cloudBusy)
                .accessibilityIdentifier(AccessibilityID.prefsChange)

                if pendingCloudChange {
                    Text(L10n.Cloud.finishBeforePasswordChange)
                        .font(.footnote)
                        .foregroundStyle(CalmColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 60)
                        .padding(.trailing, 16)
                        .padding(.bottom, 12)
                }
            }
        }
    }

    private func syncAndBackupSection(pendingOperation: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CalmSectionHeader(L10n.Settings.syncAndBackups)

            CalmCard(contentPadding: EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)) {
                syncControls(pendingOperation: pendingOperation)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)

                if settings.conflictCount > 0 || settings.hasPostponedConflicts {
                    CalmDivider(leadingInset: 60, trailingInset: 16)

                    NavigationLink {
                        CloudConflictsView(settings: settings)
                    } label: {
                        HStack {
                            if settings.conflictCount > 0 {
                                CloudConflictLabel(count: settings.conflictCount)
                            } else {
                                Label(L10n.Conflicts.postponed, systemImage: "icloud")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(CalmColor.ink)
                            }
                            Spacer()
                            Image(systemName: "chevron.forward")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(CalmColor.secondary)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(minHeight: CalmLayout.minTapTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AccessibilityID.prefsConflicts)
                }

                if pendingOperation == nil && (settings.isEnableCloudSync || settings.isCloudAlreadyUsed) {
                    CalmDivider(leadingInset: 60, trailingInset: 16)

                    Button(role: .destructive) {
                        settings.showDeleteCloudConfirm = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "icloud.slash")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(CalmColor.expiring)
                                .frame(width: 32, height: 32)
                                .background(CalmColor.expiringSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .accessibilityHidden(true)

                            Text(L10n.Cloud.deleteData)
                                .font(.body)
                                .foregroundStyle(CalmColor.expiring)

                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(settings.cloudBusy)
                    .accessibilityIdentifier(AccessibilityID.prefsDeleteCloud)
                }

                CalmDivider(leadingInset: 60, trailingInset: 16)

                NavigationLink(destination: BackupWizardView(app: app)) {
                    navigationRow(
                        icon: "square.and.arrow.up",
                        title: L10n.Settings.backup,
                        detail: settings.lastBackupDate?.formatted(date: .abbreviated, time: .omitted)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.prefsExport)

                CalmDivider(leadingInset: 60, trailingInset: 16)

                NavigationLink(destination: ImportView(app: app, merge: true)) {
                    navigationRow(icon: "square.and.arrow.down", title: L10n.Common.importData, detail: nil)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.prefsImport)
            }

            if let lastBackupDate = settings.lastBackupDate {
                Text(L10n.Settings.lastBackup(lastBackupDate.formatted(date: .abbreviated, time: .shortened)))
                    .font(.caption)
                    .foregroundStyle(CalmColor.secondary)
                    .padding(.horizontal, 6)
            }
        }
    }

    private func syncControls(pendingOperation: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if pendingOperation != nil || settings.needsReconnect {
                HStack {
                    rowIconLabel(icon: "icloud", title: L10n.Cloud.sync)
                    Spacer()
                    if settings.cloudBusy { ProgressView() }
                }
                syncStatus(pendingOperation ?? L10n.Cloud.syncOffOnDevice)

                if pendingOperation != nil {
                    Button(L10n.Cloud.resume, action: settings.continuePendingOperation)
                        .buttonStyle(.calmPrimary(height: CalmLayout.minTapTarget))
                        .padding(.top, 8)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { reconnectActions }
                            .fixedSize(horizontal: true, vertical: false)
                        VStack(spacing: 8) { reconnectActions }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                }
            } else {
                Toggle(isOn: Binding(
                    get: { cloudEnabled && settings.isEnableCloudSync },
                    set: { settings.onChangeCloudSync($0) }
                )) {
                    rowIconLabel(icon: "icloud", title: L10n.Cloud.syncOnDevice)
                }
                .tint(CalmColor.switchOn)
                .disabled(!cloudEnabled && !settings.cloudSyncAvailable)
                .accessibilityIdentifier(AccessibilityID.prefsSync)

                if cloudEnabled { syncStatus(settings.syncStatusText) }
            }
        }
        .disabled(settings.cloudBusy)
    }

    private func syncStatus(_ message: String) -> some View {
        Text(message)
            .font(.footnote)
            .foregroundStyle(CalmColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 44)
            .accessibilityIdentifier(AccessibilityID.prefsSyncStatus)
    }

    @ViewBuilder
    private var reconnectActions: some View {
        reconnectButton(L10n.Cloud.reconnect, primary: true) { settings.onChangeCloudSync(true) }
            .accessibilityIdentifier(AccessibilityID.prefsReconnect)
        reconnectButton(L10n.Cloud.keepOff, primary: false, action: settings.stopCloudSync)
            .accessibilityIdentifier(AccessibilityID.prefsKeepSyncOff)
    }

    private func reconnectButton(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: CalmLayout.minTapTarget)
                .foregroundStyle(primary ? CalmColor.inkOnPrimary : CalmColor.ink)
                .background(primary ? CalmColor.ink : CalmColor.surfaceSubtle, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            CalmSectionHeader(L10n.Settings.about)

            CalmCard(contentPadding: EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)) {
                NavigationLink(destination: AboutView()) {
                    navigationRow(
                        icon: "info.circle",
                        title: L10n.About.title,
                        detail: appVersion.isEmpty ? nil : appVersion
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.prefsCredits)
            }
        }
    }

    private func rowIconLabel(icon: String, title: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(CalmColor.ink)
                .frame(width: 32, height: 32)
                .background(CalmColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)

            Text(title)
                .font(.body)
                .foregroundStyle(CalmColor.ink)
        }
    }

    private func navigationRow(icon: String, title: String, detail: String?) -> some View {
        let labels = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 12))
        return HStack(spacing: 12) {
            labels {
                rowIconLabel(icon: icon, title: title)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(CalmColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CalmColor.secondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}
