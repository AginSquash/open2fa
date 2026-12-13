import SwiftUI

/// Calm Vault account detail screen (`Col 4 · Account Detail`).
/// Also reusable inside the on-demand `.inspector` on iPadOS and Mac Catalyst.
struct AccountDetailView: View {
    @Environment(AppModel.self) private var app
    @AppStorage(AppSettings.SettingsKeys.hideCodesUntilTap.rawValue) private var hideCodes = false
    let accountID: String
    var embeddedInInspector: Bool = false

    private struct Identity: Hashable {
        let session: UUID
        let account: String
        let maskedByDefault: Bool
    }

    var body: some View {
        AccountDetailContent(accountID: accountID, embeddedInInspector: embeddedInInspector, hideCodes: hideCodes)
            .id(Identity(session: app.presentationGeneration, account: accountID, maskedByDefault: hideCodes))
    }
}

/// A change of identity discards the entire disclosure state, including pending sheets.
private struct AccountDetailContent: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let accountID: String
    let embeddedInInspector: Bool
    let hideCodes: Bool

    private struct TransferRequest: Identifiable {
        let id = UUID()
        let authorization: SettingsModel.SecretAuthorization
    }

    @State private var revealed = false
    @State private var copied = false
    @State private var copiedShortcutsID = false
    @State private var copyTick = 0
    @State private var showEditSheet = false
    @State private var showReauthSheet = false
    @State private var transferRequest: TransferRequest?
    @State private var deletionRow: AccountRecord?
    @State private var confirmDelete = false
    @State private var actionError: String?
    @State private var isAuthorizingBiometrics = false

    private var code: AccountCurrentCode? {
        app.codes.codes.first { $0.id == accountID }
    }

    private var isMasked: Bool {
        hideCodes && !revealed
    }

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            if let code {
                ScrollView {
                    VStack(spacing: CalmLayout.sectionSpacing) {
                        heroCodeCard(code)
                        metadataCard(code)
                        secretKeyCard(code)
                        deleteCard(code)
                    }
                    .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
            } else {
                ContentUnavailableView(
                    "Account not found",
                    systemImage: "key.slash"
                )
            }
        }
        .navigationTitle(embeddedInInspector ? String(localized: "Details") : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if code != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit") {
                        showEditSheet = true
                    }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier(AccessibilityID.detailEdit)
                }
            }
        }
        .tint(CalmColor.ink)
        .onDisappear { revealed = false }
        .sensoryFeedback(.success, trigger: copyTick)
        .sheet(isPresented: $showEditSheet) {
            if let code {
                NavigationStack {
                    EditAccountView(service: code, presentedAsSheet: true)
                }
            }
        }
        .sheet(isPresented: $showReauthSheet) {
            ReauthSheet(serviceID: accountID) { auth in
                transferRequest = TransferRequest(authorization: auth)
            }
        }
        .sheet(item: $transferRequest) { request in
            TransferQRSheet(serviceID: accountID, authorization: request.authorization)
        }
        .alert("Error", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("OK", role: .cancel) { actionError = nil }
        } message: {
            Text(actionError ?? "")
        }
        .alert("Are you sure want to delete \(code?.name ?? "")?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive, action: deleteAccount)
        } message: {
            Text("This action is irreversible")
        }
    }

    private func heroCodeCard(_ code: AccountCurrentCode) -> some View {
        let isExpiring = code.type == .TOTP && code.upcomingCode != nil
        let displayCode = CodeFormatter.display(code.currentCode, isSteam: code.steam, hidden: isMasked)
        let upcoming = CodeFormatter.upcomingDisplay(code.upcomingCode, isSteam: code.steam, hidden: isMasked)

        return CalmCard(
            cornerRadius: CalmLayout.heroCardCornerRadius,
            contentPadding: EdgeInsets(top: 18, leading: 20, bottom: 20, trailing: 20)
        ) {
            VStack(spacing: 14) {
                HStack {
                    if code.type == .TOTP || code.steam {
                        LiveCyclePill(period: code.period, size: .detail, paused: !app.codes.isActive)
                    } else {
                        Text("HOTP · #\(code.hotpCounter)")
                            .font(CalmTypography.cyclePill)
                            .foregroundStyle(CalmColor.secondary)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(CalmColor.surfaceSubtle, in: Capsule())
                    }

                    Spacer()

                    Button {
                        toggleFavorite(code)
                    } label: {
                        Image(systemName: code.isFavorite ? "star.fill" : "star")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(code.isFavorite ? CalmColor.accent : CalmColor.secondary)
                            .frame(width: 36, height: 36)
                            .background(CalmColor.surfaceSubtle, in: Circle())
                            .frame(width: CalmLayout.minTapTarget, height: CalmLayout.minTapTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AccessibilityID.detailPin)
                    .accessibilityLabel(code.isFavorite ? String(localized: "Unfavorite") : String(localized: "Favorite"))
                }

                ServiceBadgeView(
                    issuer: code.issuer,
                    name: code.name,
                    customIcon: code.icon,
                    style: .hero
                )

                VStack(spacing: 3) {
                    Text(code.issuer.isEmpty ? code.name : code.issuer)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(CalmColor.ink)
                        .multilineTextAlignment(.center)

                    if !code.issuer.isEmpty {
                        Text(code.name)
                            .font(.subheadline)
                            .foregroundStyle(CalmColor.secondary)
                            .multilineTextAlignment(.center)
                    }
                }

                VStack(spacing: 4) {
                    Text(displayCode)
                        .font(code.currentCode != nil ? CalmTypography.heroCode : .title3)
                        .foregroundStyle(code.currentCode == nil ? CalmColor.secondary : (isExpiring ? CalmColor.expiring : CalmColor.ink))
                        .minimumScaleFactor(0.65)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : .snappy, value: code.currentCode)
                        .onTapGesture { copyCode(code) }
                        .accessibilityIdentifier(AccessibilityID.detailCode)
                        .accessibilityLabel(isMasked ? String(localized: "Show code") : String(localized: "Copy code"))
                        .accessibilityValue(CodeFormatter.accessibilityValue(code.currentCode, hidden: isMasked))
                        .accessibilityAddTraits(.isButton)

                    if let upcoming {
                        Text(upcoming)
                            .font(CalmTypography.upcomingCode)
                            .foregroundStyle(CalmColor.secondary)
                    }
                }
                .padding(.vertical, 4)

                Button {
                    copyCode(code)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 15, weight: .semibold))
                        Text(isMasked ? "Show code" : (copied ? "Copied" : "Copy"))
                    }
                }
                .buttonStyle(.calmPrimary(height: 48))
                .disabled(code.currentCode == nil)
                .accessibilityIdentifier(AccessibilityID.detailCopy)
                .accessibilityLabel(isMasked ? String(localized: "Show code") : String(localized: "Copy code"))

                if code.type == .HOTP {
                    Button {
                        advanceHOTP(code.id)
                    } label: {
                        Label("Next code", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.calmGlassSecondary(height: 44))
                    .accessibilityIdentifier(AccessibilityID.detailNextHOTP)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func metadataCard(_ code: AccountCurrentCode) -> some View {
        CalmCard(contentPadding: EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)) {
            metadataRow(label: "Tags") {
                if code.tags.isEmpty {
                    Text("None")
                        .font(.subheadline)
                        .foregroundStyle(CalmColor.secondary)
                } else {
                    HStack(spacing: 6) {
                        ForEach(code.tags, id: \.self) { tag in
                            Text(tag)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(CalmColor.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(CalmColor.surfaceSubtle, in: Capsule())
                        }
                    }
                }
            }

            CalmDivider(leadingInset: 16, trailingInset: 16)

            metadataRow(label: "Parameters") {
                Text(parametersSummary(for: code))
                    .font(.subheadline)
                    .foregroundStyle(CalmColor.ink)
                    .multilineTextAlignment(.trailing)
            }

            CalmDivider(leadingInset: 16, trailingInset: 16)

            metadataRow(label: "Added") {
                Text(code.creation_date.formatted(date: .abbreviated, time: .omitted))
                    .font(.subheadline)
                    .foregroundStyle(CalmColor.ink)
            }

            CalmDivider(leadingInset: 16, trailingInset: 16)

            metadataRow(label: "Shortcuts ID") {
                Button {
                    SensitivePasteboard.copy(code.id, lifetime: 60)
                    copiedShortcutsID = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1200))
                        copiedShortcutsID = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(copiedShortcutsID ? String(localized: "Copied") : code.id)
                            .font(.caption.monospaced())
                            .foregroundStyle(copiedShortcutsID ? CalmColor.copied : CalmColor.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 160, alignment: .trailing)

                        Image(systemName: copiedShortcutsID ? "checkmark" : "doc.on.doc")
                            .font(.caption)
                            .foregroundStyle(copiedShortcutsID ? CalmColor.copied : CalmColor.secondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.detailShortcutsID)
            }
        }
    }

    private func secretKeyCard(_ code: AccountCurrentCode) -> some View {
        let bioEnabled = app.dependencies.preferences.get(key: .storageLocalKeychainEnable)
            && app.dependencies.biometrics.biometryType != .none
        let symbol = bioEnabled
            ? (app.dependencies.biometrics.biometryType == .touchID ? "touchid" : "faceid")
            : "lock"

        return CalmCard(contentPadding: EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Secret key")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CalmColor.ink)

                    Text("•••• •••• •••• ••••")
                        .font(CalmTypography.monospaceSecret)
                        .foregroundStyle(CalmColor.secondary)
                }

                Spacer()

                Button {
                    requestSecretReveal()
                } label: {
                    HStack(spacing: 6) {
                        if isAuthorizingBiometrics {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: symbol)
                                .font(.system(size: 14, weight: .semibold))
                        }
                        Text("Reveal")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(CalmColor.ink)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(CalmColor.surfaceSubtle, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isAuthorizingBiometrics)
                .accessibilityIdentifier(AccessibilityID.detailRevealSecret)
            }
        }
    }

    private func deleteCard(_ code: AccountCurrentCode) -> some View {
        Button("Delete account") {
            deletionRow = code.source
            confirmDelete = true
        }
        .buttonStyle(.calmDestructiveCard)
        .accessibilityIdentifier(AccessibilityID.detailDelete)
    }

    private func metadataRow<Value: View>(label: LocalizedStringKey, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(CalmColor.secondary)
            Spacer(minLength: 8)
            value()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func parametersSummary(for code: AccountCurrentCode) -> String {
        if code.steam {
            return String(format: String(localized: "Steam Guard · %d s"), code.period)
        }
        let algo = code.algorithm.rawValue.uppercased()
        if code.type == .HOTP {
            return String(format: String(localized: "HOTP · %@ · %d digits"), algo, code.digits)
        }
        return String(format: String(localized: "TOTP · %@ · %d digits · %d s"), algo, code.digits, code.period)
    }

    private func copyCode(_ code: AccountCurrentCode) {
        if isMasked {
            revealed = true
            return
        }
        guard SensitivePasteboard.copy(code, at: Date()) else { return }
        copyTick += 1
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            copied = false
        }
    }

    private func toggleFavorite(_ code: AccountCurrentCode) {
        do {
            guard let editor = app.editor else { throw AccountEditorError.locked }
            try editor.setFavorite(id: code.id, !code.isFavorite)
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func advanceHOTP(_ id: String) {
        do {
            guard let editor = app.editor else { throw AccountEditorError.locked }
            try editor.advanceHOTP(id: id)
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func requestSecretReveal() {
        let bioEnabled = app.dependencies.preferences.get(key: .storageLocalKeychainEnable)
            && app.dependencies.biometrics.biometryType != .none
        if bioEnabled {
            isAuthorizingBiometrics = true
            Task { @MainActor in
                defer { isAuthorizingBiometrics = false }
                if let auth = try? await app.settings?.authorizeSecret(id: accountID, biometrics: app.dependencies.biometrics) {
                    transferRequest = TransferRequest(authorization: auth)
                } else {
                    showReauthSheet = true
                }
            }
        } else {
            showReauthSheet = true
        }
    }

    private func deleteAccount() {
        do {
            guard let editor = app.editor else { throw AccountEditorError.locked }
            try editor.delete(id: accountID, replacing: deletionRow)
            if !embeddedInInspector {
                dismiss()
            }
        } catch {
            actionError = error.localizedDescription
        }
    }
}
