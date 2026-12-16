//
//  AppDelegate.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 16.05.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import UIKit

/// iPadOS routes ⌘, to the system Settings app, even with a custom menu.
enum VaultSettingsShortcut {
    #if targetEnvironment(macCatalyst)
    static let modifiers: UIKeyModifierFlags = .command
    #else
    static let modifiers: UIKeyModifierFlags = [.command, .alternate]
    #endif
    static var label: String { modifiers.contains(.alternate) ? "⌥⌘," : "⌘," }
}

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // The store migrates Realm on first open. Sync starts only when iCloud is on.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return true }
#if DEBUG
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return true }
#endif
#if DEBUG
        guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else { return true }
#endif
        Dependencies.live.bootstrap()
        if Dependencies.live.preferences.get(key: .cloudSync) {
            application.registerForRemoteNotifications()
        }
        return true
    }

    // MARK: UISceneSession Lifecycle

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        // Called when a new scene session is being created.
        // Use this method to select a configuration to create the new scene with.
        return UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }

    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {
        // Called when the user discards a scene session.
        // If any sessions were discarded while the application was not running, this will be called shortly after application:didFinishLaunchingWithOptions.
        // Use this method to release any resources that were specific to the discarded scenes, as they will not return.
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable : Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        
        Task { @MainActor in
            completionHandler(await Dependencies.live.sync.handleRemoteNotification(userInfo))
        }
    }

    // MARK: Menu (Mac Catalyst menu bar, iPad hardware-keyboard shortcuts)

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }

        let add = UIKeyCommand(title: NSLocalizedString("Add Account", comment: ""), action: #selector(menuAdd), input: "n", modifierFlags: .command)
        let find = UIKeyCommand(title: NSLocalizedString("Find", comment: ""), action: #selector(menuFind), input: "f", modifierFlags: .command)
        let inspector = UIKeyCommand(title: NSLocalizedString("Toggle Inspector", comment: ""), action: #selector(menuInspector), input: "i", modifierFlags: .command)
        let showAll = UIKeyCommand(title: NSLocalizedString("All accounts", comment: ""), action: #selector(menuAllAccounts), input: "1", modifierFlags: .command)
        let showPinned = UIKeyCommand(title: NSLocalizedString("Pinned", comment: ""), action: #selector(menuPinnedAccounts), input: "2", modifierFlags: .command)
        let lock = UIKeyCommand(title: NSLocalizedString("Lock Open2FA", comment: ""), action: #selector(menuLock), input: "l", modifierFlags: .command)
        let prefs = UIKeyCommand(title: NSLocalizedString("Preferences", comment: "") + "…", action: #selector(menuPreferences), input: ",", modifierFlags: VaultSettingsShortcut.modifiers)
        #if !targetEnvironment(macCatalyst)
        // Keep the command available while a search text field is first responder.
        prefs.wantsPriorityOverSystemBehavior = true
        #endif

        // Even when disabled, the system Find and Italic commands claim ⌘F and ⌘I.
        // Catalyst then drops the entire inline group containing a duplicate key.
        // The vault only edits plain text and has its own search.
        builder.remove(menu: .find)
        builder.remove(menu: .textStyle)
        builder.insertChild(UIMenu(options: .displayInline, children: [add, find]), atStartOfMenu: .file)
        builder.insertChild(UIMenu(options: .displayInline, children: [showAll, showPinned, inspector]), atStartOfMenu: .view)
        builder.insertChild(UIMenu(options: .displayInline, children: [lock]), atEndOfMenu: .file)
        builder.insertChild(UIMenu(options: .displayInline, children: [prefs]), atStartOfMenu: .application)
    }

    @objc private func menuAdd(_ sender: UIKeyCommand) { NotificationCenter.default.post(name: .addAccountRequested, object: nil) }
    @objc private func menuFind(_ sender: UIKeyCommand) { NotificationCenter.default.post(name: .focusSearchRequested, object: nil) }
    @objc private func menuInspector(_ sender: UIKeyCommand) { NotificationCenter.default.post(name: .toggleInspectorRequested, object: nil) }
    @objc private func menuAllAccounts(_ sender: UIKeyCommand) { NotificationCenter.default.post(name: .selectAllAccountsRequested, object: nil) }
    @objc private func menuPinnedAccounts(_ sender: UIKeyCommand) { NotificationCenter.default.post(name: .selectPinnedAccountsRequested, object: nil) }
    @objc private func menuLock(_ sender: UIKeyCommand) { NotificationCenter.default.post(name: .lockVaultRequested, object: nil) }
    @objc private func menuPreferences(_ sender: UIKeyCommand) { NotificationCenter.default.post(name: .preferencesRequested, object: nil) }
}
