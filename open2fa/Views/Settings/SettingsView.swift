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
    @Bindable var settings: SettingsModel

    private var lastBackupDate: Date? {
        app.dependencies.preferences.date(.lastBackup)
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleShortVersionString"] as? String) ?? ""
    }

    private var timeoutFormatted: String {
        if lockTimeout == 0.0 {
            return String(localized: "Immediately")
        }
        if lockTimeout >= 60 {
            return "\(Int(lockTimeout / 60)) min."
        }
        return "\(Int(lockTimeout)) sec."
    }

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    securitySection
                    syncAndBackupSection
                    aboutSection
                }
                .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .tint(CalmColor.ink)
        .alert("iCloud already has a vault", isPresented: $settings.showCloudChoiceAlert) {
            Button("Cancel", role: .cancel) {}
            if settings.cloudMergeAllowed {
                Button("Merge with iCloud") { settings.mergeWithCloud() }
            } else {
                Button("Restore from iCloud") { settings.explainRestore() }
            }
            Button("Replace data in iCloud", role: .destructive) { settings.showReplaceCloudConfirm = true }
        } message: {
            Text(
                settings.cloudMergeAllowed
                    ? "Merge downloads this vault and uploads accounts from this device. Replace deletes iCloud data on every device, then uploads this device."
                    : "This iCloud vault uses a different encryption key. You can restore it on an empty device or replace it with this vault."
            )
        }
        .alert("Enter the iCloud vault password", isPresented: $settings.showCloudPassword) {
            SecureField("Password", text: $settings.cloudPassword)
            Button("Cancel", role: .cancel) { settings.cloudPassword = "" }
            Button("Connect") { settings.mergeWithCloud() }
        }
        .alert("Replace data in iCloud?", isPresented: $settings.showReplaceCloudConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Replace data in iCloud", role: .destructive) { settings.replaceCloudAndEnable() }
        } message: {
            Text("Data will disappear on all devices.")
        }
        .alert("Delete data from iCloud?", isPresented: $settings.showDeleteCloudConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Delete from iCloud", role: .destructive, action: settings.deleteRemoteData)
        } message: {
            Text("Data will disappear on all devices.")
        }
        .alert(
            "Error",
            isPresented: Binding(
                get: { settings.cloudErrorMessage != nil },
                set: { if !$0 { settings.cloudErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { settings.cloudErrorMessage = nil }
        } message: {
            Text(settings.cloudErrorMessage ?? "")
        }
    }

    private var securitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            CalmSectionHeader("Security")

            CalmCard(contentPadding: EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)) {
                Toggle(isOn: $settings.isEnableLocalKeychain) {
                    rowIconLabel(icon: "faceid", title: "Enable FaceID / TouchID")
                }
                .tint(CalmColor.ink)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .onChange(of: settings.isEnableLocalKeychain) { _, value in
                    settings.onChangeLocalKeychain(value)
                }
                .accessibilityIdentifier(AccessibilityID.prefsBiometric)

                if let error = settings.keychainError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(CalmColor.expiring)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                }

                CalmDivider(leadingInset: 60, trailingInset: 16)

                NavigationLink(destination: TimeoutSettingsView()) {
                    navigationRow(icon: "timer", title: "Session timeout", detail: timeoutFormatted)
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
                    rowIconLabel(icon: "eye.slash", title: "Hide codes until tapped")
                }
                .tint(CalmColor.ink)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .accessibilityIdentifier(AccessibilityID.prefsHide)

                CalmDivider(leadingInset: 60, trailingInset: 16)

                NavigationLink(destination: ChangePasswordView()) {
                    navigationRow(icon: "key.fill", title: "Change password", detail: nil)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.prefsChange)
            }
        }
    }

    private var syncAndBackupSection: some View {
        let pendingOperation = settings.pendingOperation
        return VStack(alignment: .leading, spacing: 8) {
            CalmSectionHeader("Sync & Backups")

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
                                Label("Postponed iCloud conflicts", systemImage: "icloud")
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

                            Text("Delete data from iCloud")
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
                        title: "Backup",
                        detail: lastBackupDate?.formatted(date: .abbreviated, time: .omitted)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.prefsExport)

                CalmDivider(leadingInset: 60, trailingInset: 16)

                NavigationLink(destination: ImportView(app: app, merge: true, importedSuccessfully: { _ in })) {
                    navigationRow(icon: "square.and.arrow.down", title: "Import", detail: nil)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.prefsImport)
            }

            if let lastBackupDate {
                Text(String(format: String(localized: "Last backup: %@"), lastBackupDate.formatted(date: .abbreviated, time: .shortened)))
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
                    rowIconLabel(icon: "icloud", title: "iCloud sync")
                    Spacer()
                    if settings.cloudBusy { ProgressView() }
                }
                syncStatus(pendingOperation ?? String(localized: "Sync is off on this device."))

                if pendingOperation != nil {
                    Button("Continue pending operation", action: settings.continuePendingOperation)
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
                    rowIconLabel(icon: "icloud", title: "Sync on this device")
                }
                .tint(CalmColor.ink)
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
        reconnectButton("Reconnect iCloud", primary: true) { settings.onChangeCloudSync(true) }
            .accessibilityIdentifier(AccessibilityID.prefsReconnect)
        reconnectButton("Keep sync off", primary: false, action: settings.stopCloudSync)
            .accessibilityIdentifier(AccessibilityID.prefsKeepSyncOff)
    }

    private func reconnectButton(_ title: LocalizedStringKey, primary: Bool, action: @escaping () -> Void) -> some View {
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
            CalmSectionHeader("About")

            CalmCard(contentPadding: EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)) {
                NavigationLink(destination: AboutView()) {
                    navigationRow(
                        icon: "info.circle",
                        title: "About Open2FA",
                        detail: appVersion.isEmpty ? nil : appVersion
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.prefsCredits)
            }
        }
    }

    private func rowIconLabel(icon: String, title: LocalizedStringKey) -> some View {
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

    private func navigationRow(icon: String, title: LocalizedStringKey, detail: String?) -> some View {
        HStack(spacing: 12) {
            rowIconLabel(icon: icon, title: title)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(CalmColor.secondary)
                    .lineLimit(1)
            }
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
