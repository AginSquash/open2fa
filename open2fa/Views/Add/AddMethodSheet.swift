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

    private enum ScannerResult {
        case text(String)
        case manual
        case photo(Data)
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.calmReduceMotion) private var reduceMotion
    let inWorkspace: Bool

    @State private var path: [Step] = []
    @State private var methodDetent: PresentationDetent = .medium
    @State private var pendingForm: Step?
    @State private var sheetHeight: CGFloat = 0
    @State private var showScanner = false
    @State private var scannerResult: ScannerResult?
    @State private var showFileImporter = false
    @State private var photo = QRPhotoPicker.Selection()
    @State private var hasClipboardContent = false
    @State private var alertTitle = ""
    @State private var alertMessage: String?
    @State private var googleReview: ImportViewModel?

    var body: some View {
        // Only the list of methods can be half-height. Changing selection
        // alone can be lost when the camera or Photos picker dismisses.
        // A medium detent also conflicts with the iPad keyboard on ⌘N.
        let fullHeight = inWorkspace || typeSize.isAccessibilitySize || !path.isEmpty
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
                    .disabled(pendingForm != nil)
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
                        ImportView(app: app, merge: true, review: googleReview) { dismiss() }
                    }
                case .importBackup:
                    ImportView(app: app, merge: true) { dismiss() }
                }
            }
        }
        .tint(CalmColor.ink)
        .presentationDetents(
            fullHeight ? [.large] : [.medium, .large],
            selection: fullHeight ? .constant(.large) : $methodDetent
        )
        .presentationDragIndicator(.visible)
        .onAppear {
            // Privacy-safe check on iOS 16+: does NOT read pasteboard contents or show the paste banner.
            hasClipboardContent = UIPasteboard.accountImport.hasStrings || UIPasteboard.accountImport.hasImages
        }
        .onChange(of: path.isEmpty) { _, isEmpty in
            if isEmpty {
                googleReview = nil
                methodDetent = .medium
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            // Pushing into the old half-height navigation stack leaves a
            // blank lower half during the slide. Let the stack resize first.
            if height > sheetHeight { presentPendingForm() }
            sheetHeight = height
        }
        .task(id: pendingForm) {
            // A system presentation that already fills the available space
            // may not resize at all. Never leave the selected method stuck.
            guard pendingForm != nil else { return }
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { presentPendingForm() }
        }
        .fullScreenCover(isPresented: $showScanner, onDismiss: handleScannerResult) {
            QRScannerView(
                onScannedCode: { finishScanning(.text($0)) },
                onChooseManual: { finishScanning(.manual) },
                onChoosePhotoData: { finishScanning(.photo($0)) }
            )
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) {
                decodeQRData(data)
            } else {
                showAlert(title: String(localized: "Error"),
                          message: String(localized: "Could not open this photo. Try another image or enter the key manually."))
            }
        }
        .modifier(QRPhotoPicker(selection: $photo, onRead: decodeQRData))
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
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(CalmColor.ink)
                        .frame(width: CalmLayout.badgeSizeSheet, height: CalmLayout.badgeSizeSheet)
                        .background(CalmColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: CalmLayout.badgeRadiusSheet, style: .continuous))
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Paste from clipboard")
                        .font(CalmTypography.issuer)
                        .foregroundStyle(CalmColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("otpauth:// link or QR image")
                        .font(CalmTypography.account)
                        .foregroundStyle(CalmColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }

                Button(action: pasteFromClipboard) {
                    Text("Paste")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CalmColor.inkOnPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .frame(minHeight: 34)
                        .background(CalmColor.ink, in: Capsule())
                        // Compact iPhone sheets scale their content down slightly.
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.addSheetClipboard)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var methodsCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)) {
            if !CalmLayout.usesDesktopLayout {
                methodRow(
                    icon: "qrcode.viewfinder",
                    title: "Scan QR code",
                    subtitle: "Use your camera",
                    identifier: AccessibilityID.addSheetScanQR
                ) {
                    showScanner = true
                }

                CalmDivider(leadingInset: typeSize.isAccessibilitySize ? 16 : 66, trailingInset: 16)

                methodRow(
                    icon: "photo",
                    title: "QR image",
                    subtitle: "Choose from Photos",
                    identifier: AccessibilityID.addSheetImageQR
                ) {
                    #if DEBUG
                    if UITestLaunch.isActive, let text = ProcessInfo.processInfo.environment["UITEST_PHOTO"] {
                        decodeQRData(QRImageEncoder.image(for: text)?.pngData() ?? Data())
                        return
                    }
                    #endif
                    photo.presented = true
                }
            } else {
                methodRow(
                    icon: "photo",
                    title: "QR image",
                    subtitle: "Choose an image file",
                    identifier: AccessibilityID.addSheetImageQR
                ) {
                    showFileImporter = true
                }
            }

            CalmDivider(leadingInset: typeSize.isAccessibilitySize ? 16 : 66, trailingInset: 16)

            methodRow(
                icon: "key",
                title: "Enter key manually",
                subtitle: "TOTP, HOTP, or Steam Guard",
                identifier: AccessibilityID.addSheetManual
            ) {
                openForm(.manual)
            }

            CalmDivider(leadingInset: typeSize.isAccessibilitySize ? 16 : 66, trailingInset: 16)

            methodRow(
                icon: "square.and.arrow.down",
                title: "Import from app",
                subtitle: ".o2fa, Aegis, 2FAS, Raivo, Bitwarden",
                identifier: AccessibilityID.addSheetImport
            ) {
                openForm(.importBackup)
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
            if !typeSize.isAccessibilitySize {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(CalmColor.ink)
                    .frame(width: CalmLayout.badgeSizeSheet, height: CalmLayout.badgeSizeSheet)
                    .background(CalmColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: CalmLayout.badgeRadiusSheet, style: .continuous))
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(CalmTypography.issuer)
                    .foregroundStyle(CalmColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(CalmTypography.account)
                    .foregroundStyle(CalmColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CalmColor.secondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func openForm(_ step: Step) {
        guard path.isEmpty, pendingForm == nil else { return }
        if inWorkspace || typeSize.isAccessibilitySize || verticalSize == .compact || methodDetent == .large {
            path.append(step)
        } else {
            pendingForm = step
            withAnimation(reduceMotion ? nil : .default) { methodDetent = .large }
        }
    }

    private func presentPendingForm() {
        guard let step = pendingForm else { return }
        pendingForm = nil
        path.append(step)
    }

    private func finishScanning(_ result: ScannerResult) {
        guard showScanner else { return }
        scannerResult = result
        showScanner = false
    }

    // Pushing a destination while the scanner and its Photos picker are
    // closing can leave the confirmation form stuck at the medium detent.
    private func handleScannerResult() {
        defer { scannerResult = nil }
        switch scannerResult {
        case .text(let raw): handleScannedOrPastedText(raw)
        case .manual: openForm(.manual)
        case .photo(let data): decodeQRData(data)
        case nil: break
        }
    }

    private func pasteFromClipboard() {
        let pasteboard = UIPasteboard.accountImport
        if let text = pasteboard.string, text.lowercased().contains("otpauth") {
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
                openForm(.google)
            } catch {
                showAlert(title: String(localized: "Error"), message: String(localized: "Could not import the Google Authenticator QR code."))
            }
            return
        }
        do {
            let parsed = try OTPAuthURL(string: trimmed)
            openForm(.confirm(ConfirmPayload(url: parsed)))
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

/// Both ways of choosing a photo can require a download from iCloud.
struct QRPhotoPicker: ViewModifier {
    struct Selection {
        var presented = false
        var item: PhotosPickerItem?
        var readFailed = false

        var isBusy: Bool { presented || item != nil || readFailed }
    }

    @Binding var selection: Selection
    let onRead: (Data) -> Void

    func body(content: Content) -> some View {
        content
            .disabled(selection.item != nil)
            .accessibilityHidden(selection.item != nil)
            .overlay {
                if selection.item != nil {
                    VStack(spacing: 16) {
                        ProgressView().accessibilityHidden(true)
                        Text("Opening photo…")
                        Button("Cancel", role: .cancel) { selection.item = nil }
                            .accessibilityIdentifier(AccessibilityID.photoReadCancel)
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                    }
                    .tint(CalmColor.ink)
                    .multilineTextAlignment(.center)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(CalmColor.canvas.ignoresSafeArea())
                }
            }
            .photosPicker(isPresented: $selection.presented, selection: $selection.item, matching: .images)
            .task(id: selection.item) {
                guard let item = selection.item else { return }
                let data = await item.loadQRImage()
                guard !Task.isCancelled, selection.item == item else { return }
                selection.item = nil
                if let data { onRead(data) } else { selection.readFailed = true }
            }
            .alert("Error", isPresented: $selection.readFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Could not open this photo. Try another image or enter the key manually.")
            }
    }
}

private extension PhotosPickerItem {
    @MainActor
    func loadQRImage() async -> Data? {
        #if DEBUG && targetEnvironment(simulator)
        // Keep the system picker and an actual selection. Only the transfer
        // from the photo library can be delayed or fail.
        if UITestLaunch.isActive, let mode = ProcessInfo.processInfo.environment["UITEST_PHOTO_READ"] {
            if mode == "delayed" { try? await Task.sleep(for: .seconds(7)) }
            guard mode != "unavailable", !Task.isCancelled else { return nil }
        }
        #endif
        return try? await loadTransferable(type: Data.self)
    }
}
