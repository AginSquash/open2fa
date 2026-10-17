//
//  AppDelegate.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 16.05.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import UIKit
import IceCream
import CloudKit
import RealmSwift

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    var syncEngine: SyncEngine?
    
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        RealmBootstrap.installDefault()

#if DEBUG
        /// Check for xcode preview
        guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else { return true }
#endif
        guard UserDefaultsService.get(key: .cloudSync) else { return true }
        
        syncEngine = SyncEngine(objects: [
            SyncObject(type: AccountObject.self)
        ])
        
        application.registerForRemoteNotifications()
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
        
        if let dict = userInfo as? [String: NSObject], let notification = CKNotification(fromRemoteNotificationDictionary: dict), let subscriptionID = notification.subscriptionID, IceCreamSubscription.allIDs.contains(subscriptionID) {
                   NotificationCenter.default.post(name: Notifications.cloudKitDataDidChangeRemotely.name, object: nil, userInfo: userInfo)
                   completionHandler(.newData)
        }
    }

    // MARK: Menu (Mac Catalyst menu bar, iPad hardware-keyboard shortcuts)

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }

        let add = UIKeyCommand(title: NSLocalizedString("Add Account", comment: ""), action: #selector(menuAdd), input: "n", modifierFlags: .command)
        let find = UIKeyCommand(title: NSLocalizedString("Find", comment: ""), action: #selector(menuFind), input: "f", modifierFlags: .command)
        let lock = UIKeyCommand(title: NSLocalizedString("Lock Open2FA", comment: ""), action: #selector(menuLock), input: "l", modifierFlags: .command)
        let prefs = UIKeyCommand(title: NSLocalizedString("Preferences", comment: "") + "…", action: #selector(menuPreferences), input: ",", modifierFlags: .command)

        builder.insertChild(UIMenu(options: .displayInline, children: [add, find]), atStartOfMenu: .file)
        builder.insertChild(UIMenu(options: .displayInline, children: [lock]), atEndOfMenu: .file)
        builder.insertChild(UIMenu(options: .displayInline, children: [prefs]), atStartOfMenu: .application)
    }

    @objc private func menuAdd() { NotificationCenter.default.post(name: .addAccountRequested, object: nil) }
    @objc private func menuFind() { NotificationCenter.default.post(name: .focusSearchRequested, object: nil) }
    @objc private func menuLock() { NotificationCenter.default.post(name: .lockVaultRequested, object: nil) }
    @objc private func menuPreferences() { NotificationCenter.default.post(name: .preferencesRequested, object: nil) }
}
