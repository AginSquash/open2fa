import SwiftUI

/// Testable state controller for `TransferQRSheet` with deterministic 45-second auto-hide and zeroization.
@MainActor
@Observable
final class TransferSecretSession {
    static let autoHideDuration: TimeInterval = 45

    private(set) var secret: String = ""
    private(set) var otpURI: String?
    private(set) var accountTitle: String = ""
    private(set) var authorization: SettingsModel.SecretAuthorization?
    private(set) var expiresAt: Date?
    private(set) var readFailed: Bool = false
    private(set) var qrError: String?
    private(set) var isExpired: Bool = false

    func open(
        serviceID: String,
        authorization: SettingsModel.SecretAuthorization,
        settings: SettingsModel?,
        clock: any AppClock
    ) {
        self.authorization = authorization
        do {
            guard let settings else { throw AccountEditorError.locked }
            let account = try settings.revealSecret(id: serviceID, authorization: authorization)
            secret = account.secret.base32EncodedString
            accountTitle = account.issuer.isEmpty ? account.name : account.issuer
            readFailed = false
            isExpired = false
            expiresAt = clock.now().addingTimeInterval(Self.autoHideDuration)

            let otpURL = OTPAuthURL(
                name: account.name,
                issuer: account.issuer,
                secret: secret,
                digits: account.digits,
                period: account.period,
                algorithm: account.algorithm,
                type: account.type,
                counter: account.counter,
                steam: account.steam
            )
            do {
                otpURI = try otpURL.uri
                qrError = nil
            } catch {
                otpURI = nil
                qrError = error.localizedDescription
            }
        } catch {
            wipe()
            readFailed = true
        }
    }

    @discardableResult
    func copyKey(at date: Date, write: (String, TimeInterval) -> Void = SensitivePasteboard.copy(_:lifetime:)) -> Bool {
        guard !secret.isEmpty, let expiresAt, date < expiresAt else { return false }
        write(secret, 60)
        return true
    }

    func remainingSeconds(at date: Date) -> Int {
        guard let expiresAt else { return 0 }
        let diff = expiresAt.timeIntervalSince(date)
        guard diff > 0 else { return 0 }
        return min(Int(Self.autoHideDuration), Int(ceil(diff)))
    }

    func tick(at date: Date) {
        guard let expiresAt else { return }
        if date >= expiresAt {
            wipe()
            isExpired = true
        }
    }

    func wipe() {
        secret = ""
        otpURI = nil
        authorization = nil
        expiresAt = nil
    }
}

/// Calm Vault transfer QR sheet (`Col 8 · Transfer QR`) with 45s auto-hide and automatic zeroization on background/dismiss.
struct TransferQRSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    let serviceID: String
    let authorization: SettingsModel.SecretAuthorization

    @State private var session = TransferSecretSession()
    @State private var qrImage: UIImage?
    @State private var copiedAt: Date?

    private var copiedSecret: Bool { copiedAt != nil }

    var body: some View {
        NavigationStack {
            ZStack {
                CalmColor.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: CalmLayout.sectionSpacing) {
                        warningCard
                        qrCard
                        if !session.secret.isEmpty {
                            manualKeyCard
                        }
                    }
                    .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
            }
            .navigationTitle(titleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        clearAndDismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .accessibilityIdentifier(AccessibilityID.transferClose)
                    .accessibilityLabel(String(localized: "Close"))
                }
            }
        }
        .tint(CalmColor.ink)
        .onAppear(perform: loadSecret)
        .onDisappear {
            session.wipe()
            qrImage = nil
            copiedAt = nil
        }
        .task(id: copiedAt) {
            guard copiedAt != nil else { return }
            try? await Task.sleep(for: .milliseconds(1400))
            if !Task.isCancelled { copiedAt = nil }
        }
        .onChange(of: app.isSceneActive) { _, active in
            if !active {
                clearAndDismiss()
            }
        }
    }

    private var titleText: String {
        if session.accountTitle.isEmpty {
            return String(localized: "Transfer")
        }
        return String(format: String(localized: "Transfer · %@"), session.accountTitle)
    }

    private var warningCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(CalmColor.accent)
                .frame(width: 34, height: 34)
                .background(CalmColor.accentTrack, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)

            Text("Anyone who sees this QR code can generate your codes. Show it only to your own device.")
                .font(.footnote)
                .foregroundStyle(CalmColor.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CalmColor.surface, in: RoundedRectangle(cornerRadius: CalmLayout.bannerCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CalmLayout.bannerCornerRadius, style: .continuous)
                .strokeBorder(CalmColor.surfaceBorder, lineWidth: 1)
        )
    }

    private var qrCard: some View {
        CalmCard(
            cornerRadius: CalmLayout.heroCardCornerRadius,
            contentPadding: EdgeInsets(top: 24, leading: 20, bottom: 20, trailing: 20)
        ) {
            VStack(spacing: 16) {
                if session.readFailed {
                    Text(VaultUnlockError.needsRecovery.userFacingMessage)
                        .font(.subheadline)
                        .foregroundStyle(CalmColor.secondary)
                        .multilineTextAlignment(.center)
                } else if let qrImage {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 232, maxHeight: 232)
                        .padding(16)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.06), lineWidth: 1)
                        )
                        .accessibilityLabel("Account transfer QR code")
                        .accessibilityIdentifier(AccessibilityID.transferQR)
                } else if let qrError = session.qrError {
                    Text(qrError)
                        .font(.subheadline)
                        .foregroundStyle(CalmColor.secondary)
                        .multilineTextAlignment(.center)
                }

                autoHideTimerPill
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var autoHideTimerPill: some View {
        TimelineView(CycleClockState.schedule(endingAt: session.expiresAt)) { context in
            let remaining = session.remainingSeconds(at: context.date)
            let formatted = String(format: "0:%02d", remaining)
            let isUrgent = remaining <= 10

            HStack(spacing: 6) {
                Image(systemName: "timer")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
                Text(String(format: String(localized: "Hides in %@"), formatted))
                    .font(CalmTypography.cyclePill)
            }
            .foregroundStyle(isUrgent ? CalmColor.expiring : CalmColor.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .frame(minHeight: 30)
            .background(isUrgent ? CalmColor.expiringSurface : CalmColor.surfaceSubtle, in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AccessibilityID.transferTimer)
            .onChange(of: remaining) { _, value in
                if value == 0, session.expiresAt != nil {
                    session.tick(at: context.date)
                    qrImage = nil
                    dismiss()
                }
            }
        }
    }

    private var manualKeyCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Manual entry key")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(CalmColor.secondary)

                    Text(CodeFormatter.groupedSecret(session.secret))
                        .font(CalmTypography.monospaceSecret)
                        .foregroundStyle(CalmColor.ink)
                        .textSelection(.disabled)
                        .accessibilityLabel(Text(verbatim: session.secret))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Button {
                    let now = app.dependencies.clock.now()
                    guard session.copyKey(at: now) else { return }
                    copiedAt = now
                } label: {
                    Image(systemName: copiedSecret ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(copiedSecret ? CalmColor.copied : CalmColor.ink)
                        .frame(width: 40, height: 40)
                        .background(copiedSecret ? CalmColor.copiedSurface : CalmColor.surfaceSubtle, in: Circle())
                        .frame(width: CalmLayout.minTapTarget, height: CalmLayout.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.transferCopySecret)
                .accessibilityLabel(String(localized: "Copy secret key"))
                .accessibilityValue(copiedSecret ? String(localized: "Copied") : "")
            }
        }
    }

    private func loadSecret() {
        session.open(
            serviceID: serviceID,
            authorization: authorization,
            settings: app.settings,
            clock: app.dependencies.clock
        )
        if let uri = session.otpURI {
            qrImage = QRImageEncoder.image(for: uri, size: 500)
        } else {
            qrImage = nil
        }
    }

    private func clearAndDismiss() {
        session.wipe()
        qrImage = nil
        dismiss()
    }
}
