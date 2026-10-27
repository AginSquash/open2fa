//
//  AppSettings.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 03.06.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation

class AppSettings {
    enum SettingsKeys: String {
        case lockTimeout
        case lastCloudSync
        case lastBackup
        case hideCodesUntilTap
        case widgetNames
        case autofill
        case backupReminderDismissedUntil
    }
    
    static let possibleLockTimeout: [Double] = [15.0, 30.0, 60.0, 120.0, 180.0, 300.0, 600.0]
    
    static func setDefaultsSettings() {
        #if targetEnvironment(macCatalyst)
        // The window stays visible next to other apps, so a longer default fits desktop use.
        let timeout = 300.0
        #else
        let timeout = 60.0
        #endif
        UserDefaults.standard.set(timeout, forKey: SettingsKeys.lockTimeout.rawValue)
    }
    
    init() {
        if UserDefaults.standard.value(forKey: SettingsKeys.lockTimeout.rawValue) as? Double == nil {
            Self.setDefaultsSettings()
        }
    }
}
