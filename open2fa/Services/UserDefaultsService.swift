//
//  UDefaultsService.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 27.04.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation

final class UserDefaultsService {
    let defaults: UserDefaults

    init(_ defaults: UserDefaults) { self.defaults = defaults }

    static func isolatedSuite(_ name: String = UUID().uuidString) -> UserDefaults {
        guard let defaults = UserDefaults(suiteName: name) else { preconditionFailure("Invalid preferences suite") }
        return defaults
    }

    enum UserDefaultsTags: String {
        case storageLocalKeychainEnable
        case cloudSync
        case cloudReconnect
        case alreadyInited
        case biometricKeyStored
    }
    
    /// The exact authenticated header for which iCloud recovery and v1 cleanup succeeded.
    var cleanedCloudHeader: Data? {
        get { defaults.data(forKey: "cleanedCloudHeader") }
        set { defaults.set(newValue, forKey: "cleanedCloudHeader") }
    }

    func set(_ value: Bool, forKey key: UserDefaultsTags) {
        defaults.set(value, forKey: key.rawValue )
    }
    
    func get(key: UserDefaultsTags) -> Bool {
        return defaults.bool(forKey: key.rawValue)
    }

    func double(_ key: AppSettings.SettingsKeys) -> Double {
        defaults.double(forKey: key.rawValue)
    }

    func bool(_ key: AppSettings.SettingsKeys) -> Bool {
        defaults.bool(forKey: key.rawValue)
    }

    func date(_ key: AppSettings.SettingsKeys) -> Date? {
        defaults.object(forKey: key.rawValue) as? Date
    }

    func set(_ value: Bool, for key: AppSettings.SettingsKeys) {
        defaults.set(value, forKey: key.rawValue)
    }

    func set(_ value: Double, for key: AppSettings.SettingsKeys) {
        defaults.set(value, forKey: key.rawValue)
    }

    func set(_ value: Date?, for key: AppSettings.SettingsKeys) {
        defaults.set(value, forKey: key.rawValue)
    }
}
