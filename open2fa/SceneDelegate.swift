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
    private var privacyShield: UIView?
    private var isSceneActive = false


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
                    self.window = window
                    window.makeKeyAndVisible()
                    let (dependencies, cloud, _) = UITestLaunch.dependencies(for: launch)
                    Task { @MainActor in
                        await UITestLaunch.seed(dependencies, cloud: cloud, launch: launch)
                        window.rootViewController = UIHostingController(rootView: RootView(app: AppModel(dependencies: dependencies)))
                    }
                    return
                }
#endif
                window.rootViewController = UIHostingController(rootView: RootView(app: AppModel(dependencies: .live)))
            }
            self.window = window
            window.makeKeyAndVisible()
            NotificationCenter.default.addObserver(self, selector: #selector(captureChanged),
                                                   name: UIScreen.capturedDidChangeNotification, object: nil)
            if !connectionOptions.urlContexts.isEmpty {
                open(connectionOptions.urlContexts)
            }
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        open(URLContexts)
    }

    private func open(_ contexts: Set<UIOpenURLContext>) {
        guard let url = contexts.first?.url else { return }
        NotificationCenter.default.post(name: .openBackupRequested, object: url)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        // Called as the scene is being released by the system.
        // This occurs shortly after the scene enters the background, or when its session is discarded.
        // Release any resources associated with this scene that can be re-created the next time the scene connects.
        // The scene may re-connect later, as its session was not neccessarily discarded (see `application:didDiscardSceneSessions` instead).
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        isSceneActive = true
        NotificationCenter.default.post(name: .scenePhaseDidChange, object: ScenePhase.active)
        if window?.windowScene?.screen.isCaptured == true { return }
        hidePrivacyShield()
    }

    /// Screen recording / mirroring: keep codes off the recording.
    @objc private func captureChanged() {
        if window?.windowScene?.screen.isCaptured == true {
            showPrivacyShield()
        } else if isSceneActive {
            hidePrivacyShield()
        }
    }

    func sceneWillResignActive(_ scene: UIScene) {
        NotificationCenter.default.post(name: .scenePhaseDidChange, object: ScenePhase.inactive)
        #if !targetEnvironment(macCatalyst)
        // On the Mac, focus moving to another app must not blank the window (the user is copying a code).
        // The shield goes up when the window is hidden or minimised instead.
        showPrivacyShield()
        #endif
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        // Called as the scene transitions from the background to the foreground.
        // Use this method to undo the changes made on entering the background.
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        isSceneActive = false
        NotificationCenter.default.post(name: .scenePhaseDidChange, object: ScenePhase.background)
        showPrivacyShield()
    }

    private func showPrivacyShield() {
        guard privacyShield == nil, let window else { return }
        let shield = UIView(frame: window.bounds)
        shield.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        shield.backgroundColor = .systemBackground
        shield.isUserInteractionEnabled = true
        window.addSubview(shield)
        privacyShield = shield
    }

    private func hidePrivacyShield() {
        privacyShield?.removeFromSuperview()
        privacyShield = nil
    }
}

