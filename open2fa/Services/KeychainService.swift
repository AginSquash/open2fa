//
//  KeychainWrapper.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 26.06.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import Foundation
import KeychainAccess
import LocalAuthentication

@MainActor
class KeychainService {
    enum KTag: String {
        case key = "key"
        case salt = "salt"
        case iv_kvc = "iv_kvc"
        case kvc = "kvc"
        case cryptoParams = "cryptoParams"
    }

    private let keychainLocal: Keychain
    private let keychainBiometric: Keychain
    /// Non-nil only in tests (the unsigned test host has no Keychain entitlement).
    private var memory: [String: Data]?

    // MARK: v1 vault material (salt, check value, params). Removed once the vault is upgraded.

    func getIV_KVC() -> [UInt8]? {
        readLocal(KTag.iv_kvc).map { [UInt8]($0) }
    }

    func setIV_KVC(iv: [UInt8]) {
        writeLocal(KTag.iv_kvc, Data(iv))
    }

    func getSalt() -> String? {
        readLocal(KTag.salt).flatMap { String(data: $0, encoding: .utf8) }
    }

    func setSalt(salt: String) {
        writeLocal(KTag.salt, Data(salt.utf8))
    }

    func getKVC() -> Data? {
        readLocal(KTag.kvc)
    }

    func setKVC(kvc: Data) {
        writeLocal(KTag.kvc, kvc)
    }

    func loadParams() -> KDFParams {
        guard let data = readLocal(KTag.cryptoParams),
              let params = try? JSONDecoder().decode(KDFParams.self, from: data),
              KDFParams.isAllowed(params) else {
            return .legacy
        }
        return params
    }

    func saveParams(_ params: KDFParams) {
        guard let data = try? JSONEncoder().encode(params) else { return }
        writeLocal(KTag.cryptoParams, data)
    }

    /// v1 vault restored from a v1 iCloud record.
    func apply(_ publicData: PublicEncryptData) {
        setSalt(salt: publicData.salt)
        setIV_KVC(iv: publicData.iv_kvc)
        setKVC(kvc: publicData.kvc)
        saveParams(publicData.kdfParams)
    }

    var hasV1Vault: Bool { getKVC() != nil }

    func removeV1Items() {
        for tag in [KTag.iv_kvc, .kvc, .salt, .cryptoParams, .key] { writeLocal(tag, nil) }
    }

    // MARK: Vault data key (DEK), readable only after biometrics

    func getKey(context: LAContext) -> Data? {
        if let memory { return memory[KTag.key.rawValue] }
        let biometric = keychainBiometric.authenticationContext(context)
        guard let data = try? biometric.getData(KTag.key.rawValue), !data.isEmpty else { return nil }
        return data
    }

    #if DEBUG
    /// In-memory only. Tests use this to force the keychain toggle to roll back.
    var failWrites = false
    #endif

    func setKey(_ key: Data, context: LAContext? = nil) throws {
        if memory != nil {
            #if DEBUG
            if failWrites { throw CocoaError(.fileWriteUnknown) }
            #endif
            memory?[KTag.key.rawValue] = key
            UserDefaultsService.set(true, forKey: .biometricKeyStored)
            return
        }
        var writer = keychainBiometric
        if let context {
            writer = writer.authenticationContext(context)
        }
        try writer.set(key, key: KTag.key.rawValue)
        try? keychainLocal.remove(KTag.key.rawValue)
        UserDefaultsService.set(true, forKey: .biometricKeyStored)
    }

    func removeKey() {
        if memory != nil {
            memory?[KTag.key.rawValue] = nil
        } else {
            try? keychainLocal.remove(KTag.key.rawValue)
            try? keychainBiometric.remove(KTag.key.rawValue)
        }
        UserDefaultsService.set(false, forKey: .biometricKeyStored)
    }

    func reset() {
        removeV1Items()
        removeKey()
    }

    // MARK: Storage

    private func readLocal(_ tag: KTag) -> Data? {
        if let memory { return memory[tag.rawValue] }
        return try? keychainLocal.getData(tag.rawValue)
    }

    private func writeLocal(_ tag: KTag, _ value: Data?) {
        if memory != nil {
            memory?[tag.rawValue] = value
            return
        }
        if let value {
            keychainLocal[data: tag.rawValue] = value
        } else {
            try? keychainLocal.remove(tag.rawValue)
        }
    }

    init(inMemory: Bool = false) {
        self.memory = inMemory ? [:] : nil
        self.keychainLocal = Keychain(service: "com.vladvrublevsky.open2fa.local")
            .synchronizable(false)
            .accessibility(.whenUnlockedThisDeviceOnly)
        self.keychainBiometric = Keychain(service: "com.vladvrublevsky.open2fa.biometric")
            .synchronizable(false)
            .accessibility(.whenUnlockedThisDeviceOnly, authenticationPolicy: .biometryCurrentSet)
    }
}
