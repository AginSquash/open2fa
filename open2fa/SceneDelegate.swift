//
//  SceneDelegate.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 16.05.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import UIKit
import SwiftUI

class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?
    private weak var appModel: AppModel?
    private var privacyShield: UIView?
    private var phase = ScenePhaseShim.background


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
                    launch.applyStandardDefaults()
                    UIView.setAnimationsEnabled(false)
                    window.rootViewController = UIViewController()
                    install(window, in: windowScene)
                    let (dependencies, cloud, _) = UITestLaunch.dependencies(for: launch)
                    Task { @MainActor in
                        await UITestLaunch.seed(dependencies, cloud: cloud, launch: launch)
                        guard self.window === window else { return }
                        self.showApp(AppModel(dependencies: dependencies), in: window)
                        self.open(connectionOptions.urlContexts)
                        self.updatePrivacyShield()
                        if let fixture = launch.twoFASFixture { self.presentFixture(fixture, in: window) }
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
        let documents = URL.documentsDirectory
        let fixture = documents.appending(path: "Open2FATest-\(id.uuidString).2fas")
        let json = #"{"services":[{"secret":"MY======","name":"Picker account","otp":{"issuer":"UI fixture","tokenType":"TOTP"}}]}"#
        do {
            try Data(json.utf8).write(to: fixture)
            let picker = UIDocumentPickerViewController(forExporting: [fixture], asCopy: true)
            window.rootViewController?.present(picker, animated: false)
        } catch {
            assertionFailure("Could not prepare the 2FAS picker test fixture")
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
        privacyShield?.removeFromSuperview()
        privacyShield = nil
        window = nil
    }

    func sceneDidBecomeActive(_ scene: UIScene) { apply(.active) }

    func sceneWillResignActive(_ scene: UIScene) { apply(.inactive) }

    func sceneDidEnterBackground(_ scene: UIScene) { apply(.background) }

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
        let hidden = Self.needsPrivacyShield(phase: phase, captured: screen.isCaptured, platform: .current)
        window.rootViewController?.viewIfLoaded?.accessibilityElementsHidden = hidden
        if hidden { showPrivacyShield() } else { hidePrivacyShield() }
    }

    private func showPrivacyShield() {
        guard let window else { return }
        if let privacyShield {
            window.bringSubviewToFront(privacyShield)
            return
        }
        let shield = UIView(frame: window.bounds)
        shield.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        shield.backgroundColor = .systemBackground
        shield.isUserInteractionEnabled = true
        shield.accessibilityViewIsModal = true
        window.addSubview(shield)
        privacyShield = shield
    }

    private func hidePrivacyShield() {
        privacyShield?.removeFromSuperview()
        privacyShield = nil
    }
}

