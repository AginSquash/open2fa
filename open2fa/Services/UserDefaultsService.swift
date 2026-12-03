//
//  UDefaultsService.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 27.04.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation

class UserDefaultsService {
    /// Single switch for tests. Production stays on `.standard`.
    nonisolated(unsafe) static var defaults: UserDefaults = UserDefaults.standard

    enum UserDefaultsTags: String {
        case storageLocalKeychainEnable
        case cloudSync
        case alreadyInited
        case biometricKeyStored
    }
    
    /// The exact authenticated header for which iCloud recovery and v1 cleanup succeeded.
    static var cleanedCloudHeader: Data? {
        get { defaults.data(forKey: "cleanedCloudHeader") }
        set { defaults.set(newValue, forKey: "cleanedCloudHeader") }
    }

    static func set(_ value: Bool, forKey key: UserDefaultsTags) {
        defaults.set(value, forKey: key.rawValue )
    }
    
    static func get(key: UserDefaultsTags) -> Bool {
        return defaults.bool(forKey: key.rawValue)
    }

    static func double(_ key: AppSettings.SettingsKeys) -> Double {
        defaults.double(forKey: key.rawValue)
    }

    static func bool(_ key: AppSettings.SettingsKeys) -> Bool {
        defaults.bool(forKey: key.rawValue)
    }

    static func date(_ key: AppSettings.SettingsKeys) -> Date? {
        defaults.object(forKey: key.rawValue) as? Date
    }

    static func set(_ value: Bool, for key: AppSettings.SettingsKeys) {
        defaults.set(value, forKey: key.rawValue)
    }

    static func set(_ value: Double, for key: AppSettings.SettingsKeys) {
        defaults.set(value, forKey: key.rawValue)
    }

    static func set(_ value: Date?, for key: AppSettings.SettingsKeys) {
        defaults.set(value, forKey: key.rawValue)
    }
}
