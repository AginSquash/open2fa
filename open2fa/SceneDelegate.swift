//
//  SceneDelegate.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 16.05.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import UIKit
import SwiftUI
import LocalAuthentication

class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?
    private weak var appModel: AppModel?
    private var privacyShield: UIView?
    private var shieldBiometry: LAContext.BiometricType?
    private var phase = ScenePhaseShim.background
    #if DEBUG && targetEnvironment(simulator)
    private var simulateCapture = false
    #endif


    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        // Use this method to optionally configure and attach the UIWindow `window` to the provided UIWindowScene `scene`.
        // If using a storyboard, the `window` property will automatically be initialized and attached to the scene.
        // This delegate does not imply the connecting scene or session are new (see `application:configurationForConnectingSceneSession` instead).
        
        // Create the SwiftUI view that provides the window contents.
        
        
        // Use a UIHostingController as window root view controller.
        if let windowScene = scene as? UIWindowScene {
            #if targetEnvironment(macCatalyst)
            if let titlebar = windowScene.titlebar {
                titlebar.titleVisibility = .hidden
                titlebar.toolbar = nil
            }
            windowScene.sizeRestrictions?.minimumSize = CGSize(width: 360, height: 520)
            #endif
            
            let window = UIWindow(windowScene: windowScene)
            // Unit tests are hosted by the app; keep the real UI (CloudKit, Keychain) out of them.
            if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
                window.rootViewController = UIViewController()
            } else {
#if DEBUG
                if UITestLaunch.isActive {
                    let launch = UITestLaunch.current()
                    let simulateInteractions = ProcessInfo.processInfo.arguments.contains("-uiSimulateInteractions")
                    // On iOS 26 XCTest waits indefinitely for the system context-menu animation.
                    if ProcessInfo.processInfo.arguments.contains("-uiStaticMenus") {
                        UIView.setAnimationsEnabled(false)
                    }
                    if ProcessInfo.processInfo.arguments.contains("-uiDark") {
                        window.overrideUserInterfaceStyle = .dark
                    }
                    window.rootViewController = UIViewController()
                    install(window, in: windowScene)
                    let (dependencies, cloud, biometrics) = UITestLaunch.dependencies(for: launch)
                    if simulateInteractions {
                        biometrics.onPrompt = { [weak self] in
                            guard let self, appModel?.phase == .unlocked else { return }
                            self.apply(.inactive)
                            Task { @MainActor in
                                await Task.yield()
                                if self.phase == .inactive { self.apply(.active) }
                            }
                        }
                    }
                    Task { @MainActor in
                        await UITestLaunch.seed(dependencies, cloud: cloud, launch: launch)
                        guard self.window === window else { return }
                        let model = AppModel(dependencies: dependencies)
                        if let fixture = launch.incomingBackup {
                            do {
                                let file = try await UITestLaunch.backupFixture(fixture, in: dependencies.extensionFolder)
                                model.receiveBackup(file)
                            } catch {
                                assertionFailure("Could not prepare encrypted test backup")
                            }
                        }
                        self.showApp(model, in: window)
                        self.open(connectionOptions.urlContexts)
                        self.updatePrivacyShield()
                        if let fixture = launch.pickerFixture { self.presentFixture(fixture, in: window) }
                    }
                    return
                }
#endif
                showApp(AppModel(dependencies: .live), in: window)
            }
            install(window, in: windowScene)
            if !connectionOptions.urlContexts.isEmpty {
                open(connectionOptions.urlContexts)
            }
        }
    }

#if DEBUG
    private func presentFixture(_ id: UUID, in window: UIWindow) {
        let environment = ProcessInfo.processInfo.environment
        guard let ext = environment["UITEST_DOCUMENT_TYPE"], ["2fas", "json", "txt", "png"].contains(ext),
              let contents = environment["UITEST_DOCUMENT"] else {
            assertionFailure("A synthetic picker fixture requires a supported extension and file contents")
            return
        }
        let fixture = URL.temporaryDirectory.appending(path: "Open2FATest-\(id.uuidString).\(ext)")
        do {
            let bytes = ext == "png" ? QRImageEncoder.image(for: contents)?.pngData() : Data(contents.utf8)
            guard let bytes else { return assertionFailure("Could not encode the fixture image") }
            try bytes.write(to: fixture)
            let picker = UIDocumentPickerViewController(forExporting: [fixture], asCopy: true)
            window.rootViewController?.present(picker, animated: false)
        } catch {
            assertionFailure("Could not prepare the document picker test fixture")
        }
    }
#endif

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        open(URLContexts)
    }

    func showApp(_ app: AppModel, in window: UIWindow) {
        appModel = app
        // UIHostingController can be installed after activation. Seed the owning window's
        // actual state and deliver subsequent changes to this model only.
        if let scene = window.windowScene {
            switch scene.activationState {
            case .foregroundActive: app.noteScenePhase(.active)
            case .background: app.noteScenePhase(.background)
            default: app.noteScenePhase(.inactive)
            }
        }
        window.rootViewController = UIHostingController(rootView: RootView(app: app))
    }

    private func open(_ contexts: Set<UIOpenURLContext>) {
        guard let url = contexts.first?.url else { return }
        appModel?.receiveBackup(url)
    }

    private func install(_ window: UIWindow, in scene: UIWindowScene) {
        self.window = window
        switch scene.activationState {
        case .foregroundActive: phase = .active
        case .foregroundInactive: phase = .inactive
        default: phase = .background
        }
        NotificationCenter.default.addObserver(self, selector: #selector(updatePrivacyShield),
                                               name: UIScreen.capturedDidChangeNotification, object: nil)
        updatePrivacyShield()
        window.makeKeyAndVisible()
        updatePrivacyShield()
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        disconnectWindow()
    }

    /// The app model owns this window's session. Dropping the view alone can leave a
    /// retained editor, a pending authentication, or the sync callback with access to it.
    func disconnectWindow() {
        phase = .background
        updatePrivacyShield()
        appModel?.lock()
        appModel = nil
        NotificationCenter.default.removeObserver(self, name: UIScreen.capturedDidChangeNotification, object: nil)
        window?.isHidden = true
        window?.rootViewController = nil
        hidePrivacyShield()
        window = nil
    }

    func sceneDidBecomeActive(_ scene: UIScene) { apply(.active) }

    func sceneWillResignActive(_ scene: UIScene) { apply(.inactive) }

    func sceneDidEnterBackground(_ scene: UIScene) {
        #if DEBUG && targetEnvironment(simulator)
        simulateCapture = UITestLaunch.isActive && ProcessInfo.processInfo.arguments.contains("-uiCaptureOnReturn")
        #endif
        apply(.background)
    }

    private func apply(_ phase: ScenePhaseShim) {
        self.phase = phase
        updatePrivacyShield()
        let swiftUIPhase: ScenePhase
        switch phase {
        case .active: swiftUIPhase = .active
        case .inactive: swiftUIPhase = .inactive
        case .background: swiftUIPhase = .background
        }
        appModel?.noteScenePhase(swiftUIPhase)
    }

    static func needsPrivacyShield(phase: ScenePhaseShim, captured: Bool, platform: LockPlatform) -> Bool {
        captured || phase == .background || (phase == .inactive && platform == .iPhone)
    }

    @objc private func updatePrivacyShield() {
        guard let window, let screen = window.windowScene?.screen else { return }
        var captured = screen.isCaptured
        #if DEBUG && targetEnvironment(simulator)
        captured = captured || simulateCapture
        #endif
        let hidden = Self.needsPrivacyShield(phase: phase, captured: captured, platform: .current)
        window.rootViewController?.viewIfLoaded?.accessibilityElementsHidden = hidden
        if hidden {
            let prompt = phase == .inactive && !captured ? appModel?.biometricPrompt : nil
            showPrivacyShield(prompt: prompt == LAContext.BiometricType.none ? nil : prompt)
        } else {
            hidePrivacyShield()
        }
    }

    private func showPrivacyShield(prompt: LAContext.BiometricType?) {
        guard let window else { return }
        if let privacyShield, shieldBiometry == prompt {
            window.bringSubviewToFront(privacyShield)
            return
        }
        hidePrivacyShield()
        let shield = UIView(frame: window.bounds)
        shield.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        shield.backgroundColor = .systemBackground
        shield.isUserInteractionEnabled = true
        shield.accessibilityViewIsModal = true
        let cover = UIHostingConfiguration {
            if let prompt {
                UnlockView(biometry: prompt.rawValue, accountCount: 0, onRetry: {}, onUsePassword: {})
                    .accessibilityHidden(true)
            } else {
                AppSwitcherView()
            }
        }
        .margins(.all, 0)
        .makeContentView()
        cover.accessibilityIdentifier = prompt == nil ? AccessibilityID.privacyCover : "privacy.unlock"
        cover.frame = shield.bounds
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.isUserInteractionEnabled = false
        shield.addSubview(cover)
        window.addSubview(shield)
        // UIKit may take the app switcher snapshot as soon as the scene callback returns.
        shield.layoutIfNeeded()
        privacyShield = shield
        shieldBiometry = prompt
    }

    private func hidePrivacyShield() {
        privacyShield?.removeFromSuperview()
        privacyShield = nil
        shieldBiometry = nil
    }
}

/// Static, opaque artwork. Never include a snapshot of the vault or any session state.
private struct AppSwitcherView: View {
    var body: some View {
        ZStack {
            CalmColor.canvas
            VStack(spacing: 12) {
                VaultMarkView(size: 96, showDecorativeRings: true)
                    .background {
                        RadialGradient(colors: [CalmColor.brandOrange.opacity(0.13), .clear],
                                       center: .center, startRadius: 10, endRadius: 194)
                            .frame(width: 388, height: 388)
                    }
                Text(L10n.Common.appName)
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .foregroundStyle(CalmColor.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 24)
        }
        .ignoresSafeArea()
    }
}
