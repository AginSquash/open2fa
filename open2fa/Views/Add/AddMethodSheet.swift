import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Calm Vault account addition sheet (`Col 5 · Add Sheet`) with 4 methods and privacy-safe clipboard card.
struct AddMethodSheet: View {
    struct ConfirmPayload: Hashable {
        let id = UUID()
        let url: OTPAuthURL

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    enum Step: Hashable {
        case manual
        case confirm(ConfirmPayload)
        case importBackup
        case google
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Binding var selectedDetent: PresentationDetent

    @State private var path: [Step] = []
    @State private var showScanner = false
    @State private var showFileImporter = false
    @State private var showPhotosPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var hasClipboardContent = false
    @State private var alertTitle = ""
    @State private var alertMessage: String?
    @State private var googleReview: ImportViewModel?

    private var supportsCameraScanner: Bool {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        true
        #else
        false
        #endif
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                CalmColor.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: CalmLayout.sectionSpacing) {
                        if hasClipboardContent {
                            clipboardCard
                        }
                        methodsCard
                    }
                    .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle("Add Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .manual:
                    ManualEntryView(onSaved: { dismiss() })
                case .confirm(let payload):
                    ConfirmAccountView(parsed: payload.url, onSaved: { dismiss() })
                case .google:
                    if let googleReview {
                        ImportView(app: app, merge: true, review: googleReview) { _ in dismiss() }
                    }
                case .importBackup:
                    ImportView(app: app, merge: true) { succeeded in
                        if succeeded { dismiss() }
                    }
                }
            }
        }
        .tint(CalmColor.ink)
        .onAppear {
            // Privacy-safe check on iOS 16+: does NOT read pasteboard contents or show the paste banner.
            hasClipboardContent = UIPasteboard.general.hasStrings || UIPasteboard.general.hasImages
        }
        .onChange(of: path.isEmpty) { _, isEmpty in
            if isEmpty { googleReview = nil }
            selectedDetent = isEmpty ? .medium : .large
        }
        .fullScreenCover(isPresented: $showScanner) {
            QRScannerView(
                onScannedCode: { raw in
                    showScanner = false
                    handleScannedOrPastedText(raw)
                },
                onChooseManual: {
                    showScanner = false
                    path.append(.manual)
                },
                onChoosePhotoData: { data in
                    showScanner = false
                    decodeQRData(data)
                }
            )
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) {
                decodeQRData(data)
            } else {
                showAlert(title: String(localized: "Error"), message: String(localized: "No QR code found in the image"))
            }
        }
        .photosPicker(isPresented: $showPhotosPicker, selection: $selectedPhotoItem, matching: .images)
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            Task { @MainActor in
                selectedPhotoItem = nil
                if let data = try? await item.loadTransferable(type: Data.self) {
                    decodeQRData(data)
                } else {
                    showAlert(title: String(localized: "Error"), message: String(localized: "No QR code found in the image"))
                }
            }
        }
        .alert(alertTitle, isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
            Button("OK", role: .cancel) {
                alertMessage = nil
            }
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private var clipboardCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
            HStack(spacing: 12) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(CalmColor.ink)
                    .frame(width: CalmLayout.badgeSizeSheet, height: CalmLayout.badgeSizeSheet)
                    .background(CalmColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: CalmLayout.badgeRadiusSheet, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Paste from clipboard")
                        .font(CalmTypography.issuer)
                        .foregroundStyle(CalmColor.ink)
                    Text("otpauth:// link or QR image")
                        .font(CalmTypography.account)
                        .foregroundStyle(CalmColor.secondary)
                }

                Spacer(minLength: 8)

                Button("Paste", action: pasteFromClipboard)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CalmColor.inkOnPrimary)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(CalmColor.ink, in: Capsule())
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AccessibilityID.addSheetClipboard)
            }
        }
    }

    private var methodsCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)) {
            if supportsCameraScanner {
                methodRow(
                    icon: "qrcode.viewfinder",
                    title: "Scan QR code",
                    subtitle: "Use your camera",
                    identifier: AccessibilityID.addSheetScanQR
                ) {
                    showScanner = true
                }

                CalmDivider(leadingInset: 66, trailingInset: 16)
            }

            #if os(iOS) && !targetEnvironment(macCatalyst)
            methodRow(
                icon: "photo",
                title: "QR image",
                subtitle: "Choose from Photos",
                identifier: AccessibilityID.addSheetImageQR
            ) {
                showPhotosPicker = true
            }
            #else
            methodRow(
                icon: "photo",
                title: "QR image",
                subtitle: "Choose an image file",
                identifier: AccessibilityID.addSheetImageQR
            ) {
                showFileImporter = true
            }
            #endif

            CalmDivider(leadingInset: 66, trailingInset: 16)

            methodRow(
                icon: "key",
                title: "Enter key manually",
                subtitle: "TOTP, HOTP, or Steam Guard",
                identifier: AccessibilityID.addSheetManual
            ) {
                path.append(.manual)
            }

            CalmDivider(leadingInset: 66, trailingInset: 16)

            methodRow(
                icon: "square.and.arrow.down",
                title: "Import from app",
                subtitle: ".o2fa, Aegis, 2FAS, Raivo, Bitwarden",
                identifier: AccessibilityID.addSheetImport
            ) {
                path.append(.importBackup)
            }
        }
    }

    private func methodRow(
        icon: String,
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            methodRowLabel(icon: icon, title: title, subtitle: subtitle)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private func methodRowLabel(
        icon: String,
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(CalmColor.ink)
                .frame(width: CalmLayout.badgeSizeSheet, height: CalmLayout.badgeSizeSheet)
                .background(CalmColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: CalmLayout.badgeRadiusSheet, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(CalmTypography.issuer)
                    .foregroundStyle(CalmColor.ink)
                Text(subtitle)
                    .font(CalmTypography.account)
                    .foregroundStyle(CalmColor.secondary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CalmColor.secondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func pasteFromClipboard() {
        let pasteboard = UIPasteboard.general
        if let text = pasteboard.string, text.contains("otpauth") {
            handleScannedOrPastedText(text)
        } else if let image = pasteboard.image, let text = QRImageDecoder.decode(image).first {
            handleScannedOrPastedText(text)
        } else {
            showAlert(title: String(localized: "Error"), message: String(localized: "Nothing to paste"))
        }
    }

    private func decodeQRData(_ data: Data) {
        if let text = QRImageDecoder.decode(data: data).first {
            handleScannedOrPastedText(text)
        } else {
            showAlert(title: String(localized: "Error"), message: String(localized: "No QR code found in the image"))
        }
    }

    private func handleScannedOrPastedText(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if URLComponents(string: trimmed)?.scheme?.lowercased() == "otpauth-migration" {
            do {
                let review = ImportViewModel(app: app)
                try review.reviewGoogle(trimmed)
                googleReview = review
                path.append(.google)
            } catch {
                showAlert(title: String(localized: "Error"), message: String(localized: "Could not import the Google Authenticator QR code."))
            }
            return
        }
        do {
            let parsed = try OTPAuthURL(string: trimmed)
            path.append(.confirm(ConfirmPayload(url: parsed)))
        } catch {
            showAlert(
                title: String(localized: "Error"),
                message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            )
        }
    }

    private func showAlert(title: String, message: String) {
        alertTitle = title
        alertMessage = message
    }
}
