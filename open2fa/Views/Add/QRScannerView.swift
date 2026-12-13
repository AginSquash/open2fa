import SwiftUI
#if os(iOS) && !targetEnvironment(macCatalyst)
import AVFoundation
import CodeScanner
import PhotosUI
import UIKit

@MainActor
@Observable
final class ScannerAccess {
    enum State: Equatable { case requesting, ready, denied, restricted, unavailable }
    private(set) var state: State = .requesting
    private var requesting = false
    private let status: () -> AVAuthorizationStatus
    private let request: () async -> Bool

    init(status: @escaping () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .video) },
         request: @escaping () async -> Bool = { await AVCaptureDevice.requestAccess(for: .video) }) {
        self.status = status
        self.request = request
    }

    func refresh() async {
        guard !requesting else { return }
        if status() == .notDetermined {
            requesting = true
            state = .requesting
            _ = await request()
            requesting = false
        }
        // The user can change Settings while this scene is inactive.
        switch status() {
        case .authorized: state = .ready
        case .restricted: state = .restricted
        case .denied: state = .denied
        default: state = .unavailable
        }
    }

    func failed() {
        guard state == .ready else { return }
        state = status() == .denied ? .denied : .unavailable
    }
}
#endif

/// Full-screen Calm Vault QR scanner (`Col 6 · QR Scanner`) with orange `#FF8A1A` corner brackets.
struct QRScannerView: View {
    let onScannedCode: (String) -> Void
    let onChooseManual: () -> Void
    let onChoosePhotoData: (Data) -> Void

    @Environment(\.dismiss) private var dismiss

    #if os(iOS) && !targetEnvironment(macCatalyst)
    @State private var isTorchOn = false
    @State private var showPhotosPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @Environment(\.scenePhase) private var scenePhase
    @State private var access = ScannerAccess()
    @State private var photoError = false
    #endif

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            #if os(iOS) && !targetEnvironment(macCatalyst)
            switch access.state {
            case .requesting:
                ProgressView().tint(.white)
            case .ready:
                if scenePhase == .active && !showPhotosPicker && selectedPhotoItem == nil {
                    scannerLayer
                }
            case .denied, .restricted, .unavailable:
                cameraUnavailableView
            }
            #else
            macFallbackView
            #endif
        }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        .task(id: scenePhase) {
            if scenePhase == .active {
                await access.refresh()
            } else {
                setTorch(false)
            }
        }
        .onDisappear { setTorch(false) }
        .photosPicker(isPresented: $showPhotosPicker, selection: $selectedPhotoItem, matching: .images)
        .task(id: selectedPhotoItem) {
            guard let item = selectedPhotoItem else { return }
            let data = try? await item.loadTransferable(type: Data.self)
            guard !Task.isCancelled, selectedPhotoItem == item else { return }
            selectedPhotoItem = nil
            if let data { onChoosePhotoData(data) } else { photoError = true }
        }
        .alert("Could not open this photo. Try another image or enter the key manually.", isPresented: $photoError) {
            Button("OK", role: .cancel) {}
        }
        #endif
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    private var scannerLayer: some View {
        ZStack {
            CodeScannerView(
                codeTypes: [.qr],
                simulatedData: "otpauth://totp/GitHub:alice?secret=JBSWY3DPEHPK3PXP&issuer=GitHub"
            ) { result in
                guard access.state == .ready, scenePhase == .active, !showPhotosPicker,
                      selectedPhotoItem == nil else { return }
                switch result {
                case .success(let code):
                    setTorch(false)
                    onScannedCode(code)
                case .failure:
                    setTorch(false)
                    access.failed()
                }
            }
            .ignoresSafeArea()

            viewfinderOverlay

            VStack {
                topBar
                Spacer()
                Text("Point the camera at a QR code")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.45), in: Capsule())
                    .padding(.bottom, 24)
                bottomControls
            }
            .padding(.horizontal, CalmLayout.screenHorizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                setTorch(false)
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
            }
            .buttonStyle(.calmCircleGlass(size: 44, darkAppearance: true))
            .accessibilityLabel(String(localized: "Close"))

            Spacer()

            if hasTorch {
                Button {
                    setTorch(!isTorchOn)
                } label: {
                    Image(systemName: isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                        .font(.system(size: 17, weight: .semibold))
                }
                .buttonStyle(.calmCircleGlass(size: 44, darkAppearance: true))
                .accessibilityLabel(String(localized: "Flashlight"))
            }
        }
    }

    private var viewfinderOverlay: some View {
        GeometryReader { geo in
            let side = min(geo.size.width * 0.68, 268)
            ZStack {
                Color.black.opacity(0.46)
                    .ignoresSafeArea()
                    .reverseMask {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .frame(width: side, height: side)
                    }

                ScannerCornerBrackets()
                    .stroke(CalmColor.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    .frame(width: side, height: side)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .allowsHitTesting(false)
    }

    private var bottomControls: some View {
        CalmGlassContainer(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    setTorch(false)
                    showPhotosPicker = true
                } label: {
                    Label("From Photos", systemImage: "photo")
                }
                .buttonStyle(.calmGlassSecondary(height: 48, darkAppearance: true))

                Button {
                    setTorch(false)
                    onChooseManual()
                } label: {
                    Label("Manual", systemImage: "key")
                }
                .buttonStyle(.calmGlassSecondary(height: 48, darkAppearance: true))
            }
        }
    }

    private var cameraUnavailableView: some View {
        VStack {
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.calmCircleGlass(size: 44, darkAppearance: true))
                    .accessibilityLabel(String(localized: "Close"))
                Spacer()
            }
            ScrollView {
                VStack(spacing: 18) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(CalmColor.accent)
                        .accessibilityHidden(true)
                    Text(access.state == .unavailable ? "Camera unavailable" : "Camera access is turned off")
                        .font(CalmTypography.cardTitle)
                        .foregroundStyle(.white)
                    Text("Choose a QR image from Photos or enter the key manually.")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                    if access.state == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                        Link("Open Settings", destination: url)
                            .foregroundStyle(.white)
                            .underline()
                    }
                    if access.state == .unavailable {
                        Button("Try again") { Task { await access.refresh() } }
                            .buttonStyle(.calmGlassSecondary(height: 48, darkAppearance: true))
                    }
                    Button("From Photos") { showPhotosPicker = true }
                        .buttonStyle(.calmGlassSecondary(height: 48, darkAppearance: true))
                    Button("Enter key manually", action: onChooseManual)
                        .buttonStyle(.calmGlassSecondary(height: 48, darkAppearance: true))
                }
                .multilineTextAlignment(.center)
                .padding(.top, 24)
            }
        }
        .padding(CalmLayout.screenHorizontalPadding)
    }

    private var hasTorch: Bool {
        AVCaptureDevice.default(for: .video)?.hasTorch == true
    }

    private func setTorch(_ enabled: Bool) {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        do {
            try device.lockForConfiguration()
            device.torchMode = enabled ? .on : .off
            device.unlockForConfiguration()
            isTorchOn = enabled
        } catch {
            _debugPrint("Torch toggle failed: \(error.localizedDescription)")
        }
    }
    #endif

    private var macFallbackView: some View {
        VStack(spacing: 16) {
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 42))
                .foregroundStyle(CalmColor.accent)
            Text("Camera scanning is available on iPhone and iPad.")
                .font(.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Button("Enter key manually", action: onChooseManual)
                .buttonStyle(.calmGlassSecondary(height: 48, darkAppearance: true))
                .frame(maxWidth: 260)
        }
        .padding(32)
    }
}

private struct ScannerCornerBrackets: Shape {
    func path(in rect: CGRect) -> Path {
        let len: CGFloat = 28
        let r: CGFloat = 22
        var path = Path()

        // Top-left
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + len))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + len, y: rect.minY))

        // Top-right
        path.move(to: CGPoint(x: rect.maxX - len, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + len))

        // Bottom-right
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - len))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - len, y: rect.maxY))

        // Bottom-left
        path.move(to: CGPoint(x: rect.minX + len, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - len))

        return path
    }
}

private extension View {
    func reverseMask<Mask: View>(@ViewBuilder _ mask: () -> Mask) -> some View {
        self.mask(
            Rectangle()
                .overlay(
                    mask()
                        .blendMode(.destinationOut)
                )
        )
    }
}
