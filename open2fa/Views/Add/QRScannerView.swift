import SwiftUI
#if os(iOS) && !targetEnvironment(macCatalyst)
import AVFoundation
import CodeScanner
import UIKit

@MainActor
@Observable
final class ScannerAccess {
    enum State: Equatable { case requesting, ready, denied, restricted, unavailable }
    private(set) var state: State = .requesting
    private var requesting = false
    private let status: () -> AVAuthorizationStatus
    private let request: () async -> Bool
    private let torch: ((Bool) throws -> Void)?
    private(set) var isTorchOn = false
    var hasTorch: Bool { torch != nil || AVCaptureDevice.default(for: .video)?.hasTorch == true }

    init(status: @escaping () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .video) },
         request: @escaping () async -> Bool = { await AVCaptureDevice.requestAccess(for: .video) },
         torch: ((Bool) throws -> Void)? = nil) {
        self.status = status
        self.request = request
        self.torch = torch
    }

    func setTorch(_ enabled: Bool) {
        guard isTorchOn != enabled, !enabled || state == .ready else { return }
        do {
            if let torch {
                try torch(enabled)
            } else {
                let mode: AVCaptureDevice.TorchMode = enabled ? .on : .off
                guard let device = AVCaptureDevice.default(for: .video), device.hasTorch,
                      device.isTorchModeSupported(mode) else { return }
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                device.torchMode = mode
            }
            isTorchOn = enabled
        } catch {
            _debugPrint("Torch toggle failed: \(error.localizedDescription)")
        }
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
        setTorch(false)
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
    @State private var photo = QRPhotoPicker.Selection()
    // This view is hosted by SceneDelegate, so use the state of the owning window.
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var access = initialAccess()
    #if DEBUG && targetEnvironment(simulator)
    @State private var failNextScan = UITestLaunch.isActive && ProcessInfo.processInfo.environment["UITEST_CAMERA"] == "failOnce"
    #endif

    private static func initialAccess() -> ScannerAccess {
        #if DEBUG && targetEnvironment(simulator)
        if UITestLaunch.isActive, let mode = ProcessInfo.processInfo.environment["UITEST_CAMERA"] {
            if mode == "readyWithTorch" || mode == "failOnce" || mode == "splitExposure" {
                return ScannerAccess(status: { .authorized }, torch: { _ in })
            }
            if mode == "retry" {
                var requests = 0
                return ScannerAccess(status: { requests < 2 ? .notDetermined : .authorized }, request: {
                    requests += 1
                    return requests == 2
                })
            }
            let status: AVAuthorizationStatus = switch mode {
            case "ready": .authorized
            case "restricted": .restricted
            default: .denied
            }
            return ScannerAccess(status: { status })
        }
        #endif
        return ScannerAccess()
    }
    #endif

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            #if os(iOS) && !targetEnvironment(macCatalyst)
            switch access.state {
            case .requesting:
                ProgressView().tint(.white)
            case .ready:
                if app.isSceneActive && !photo.isBusy {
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
        .task(id: app.isSceneActive) {
            if app.isSceneActive {
                await access.refresh()
            } else {
                access.setTorch(false)
            }
        }
        .onDisappear { access.setTorch(false) }
        .modifier(QRPhotoPicker(selection: $photo, onRead: onChoosePhotoData))
        #endif
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    private var scannerLayer: some View {
        ZStack {
            CodeScannerView(
                codeTypes: [.qr],
                simulatedData: "otpauth://totp/GitHub:alice?secret=JBSWY3DPEHPK3PXP&issuer=GitHub"
            ) { result in
                guard access.state == .ready, app.isSceneActive, !photo.isBusy else { return }
                #if DEBUG && targetEnvironment(simulator)
                // CodeScanner's simulator only sends successes. Replace the first
                // result at the camera boundary, then let retry use the real callback.
                var result = result
                if failNextScan {
                    failNextScan = false
                    result = .failure(.badInput)
                }
                #endif
                switch result {
                case .success(let code):
                    access.setTorch(false)
                    onScannedCode(code)
                case .failure:
                    access.failed()
                }
            }
            .ignoresSafeArea()
            #if DEBUG && targetEnvironment(simulator)
            // Model a camera pointed at a bright display beside a dark surface.
            // Keep the scanner's input and all controls on their normal paths.
            if UITestLaunch.isActive && ProcessInfo.processInfo.environment["UITEST_CAMERA"] == "splitExposure" {
                HStack(spacing: 0) {
                    Color.white
                    Color.black
                }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
            #endif

            VStack(spacing: 12) {
                topBar
                viewfinder
                if verticalSize != .compact {
                    Text("Point the camera at a QR code")
                        .font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(CalmColor.surface, in: RoundedRectangle(cornerRadius: 24))
                        .padding(.bottom, typeSize.isAccessibilitySize ? 0 : 12)
                }
                bottomControls
            }
            .padding(.horizontal, CalmLayout.screenHorizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, verticalSize == .compact ? 8 : 24)
            .backgroundPreferenceValue(ViewfinderBounds.self) { anchor in
                if let anchor {
                    GeometryReader { geo in
                        let frame = geo[anchor]
                        Color.black.opacity(0.46)
                            .reverseMask {
                                RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .frame(width: frame.width, height: frame.height)
                                    .position(x: frame.midX, y: frame.midY)
                            }
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }
            }
            .environment(\.colorScheme, .dark)
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                access.setTorch(false)
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
            }
            .buttonStyle(.calmCircleGlass(size: 44, darkAppearance: true))
            .accessibilityIdentifier(AccessibilityID.scannerClose)
            .accessibilityLabel(String(localized: "Close"))

            Spacer()

            if access.hasTorch {
                Button {
                    access.setTorch(!access.isTorchOn)
                } label: {
                    Image(systemName: access.isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                        .font(.system(size: 17, weight: .semibold))
                }
                .buttonStyle(.calmCircleGlass(size: 44, darkAppearance: true))
                .accessibilityLabel(String(localized: "Flashlight"))
                .accessibilityAddTraits(access.isTorchOn ? .isSelected : [])
                .accessibilityIdentifier(AccessibilityID.scannerTorch)
            }
        }
    }

    // Keep the cutout aligned with the space left by the controls after text resizing or rotation.
    private struct ViewfinderBounds: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? { nil }
        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
            value = nextValue() ?? value
        }
    }

    private var viewfinder: some View {
        GeometryReader { geo in
            let side = min(geo.size.width * 0.75, geo.size.height, 268)
            // The orange guide alone fades into bright camera previews.
            let corners = ScannerCornerBrackets()
            corners
                .stroke(.black.opacity(0.8), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                .overlay {
                    corners.stroke(CalmColor.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
                .frame(width: side, height: side)
                .anchorPreference(key: ViewfinderBounds.self, value: .bounds) { $0 }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .allowsHitTesting(false)
    }

    private var bottomControls: some View {
        let stack = typeSize > .large && verticalSize != .compact
        let layout = stack ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return CalmGlassContainer(spacing: 12) {
            layout {
                Button {
                    access.setTorch(false)
                    photo.presented = true
                } label: {
                    scannerLabel("From Photos", icon: "photo")
                }
                .buttonStyle(.calmGlassSecondary(height: 48, darkAppearance: true, horizontalPadding: 12))

                Button {
                    access.setTorch(false)
                    onChooseManual()
                } label: {
                    scannerLabel("Manual", icon: "key")
                }
                .buttonStyle(.calmGlassSecondary(height: 48, darkAppearance: true, horizontalPadding: 12))
            }
        }
    }

    @ViewBuilder private func scannerLabel(_ title: LocalizedStringKey, icon: String) -> some View {
        if typeSize.isAccessibilitySize {
            Text(title).lineLimit(1).minimumScaleFactor(0.7)
        } else {
            Label(title, systemImage: icon)
        }
    }

    private var cameraUnavailableView: some View {
        VStack {
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.calmCircleGlass(size: 44, darkAppearance: true))
                    .accessibilityIdentifier(AccessibilityID.scannerClose)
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
                        Link(destination: url) {
                            Text("Open Settings")
                                .foregroundStyle(.white)
                                .underline()
                                .frame(minHeight: CalmLayout.minTapTarget)
                                .contentShape(Rectangle())
                        }
                    }
                    if access.state == .unavailable {
                        Button("Try again") { Task { await access.refresh() } }
                            .buttonStyle(.calmGlassSecondary(height: 48, darkAppearance: true))
                    }
                    Button("From Photos") { photo.presented = true }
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
