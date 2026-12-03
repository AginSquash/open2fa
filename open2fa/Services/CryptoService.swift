//
//  CryptoHandler.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 22.04.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation
import CryptoKit

typealias CryptoError = VaultCryptoError

enum VaultUnlockError: Error {
    case wrongPassword
    case needsRecovery
    case weakPassword(String)
    case incompleteVault
    case cryptoFailure
    case keyNotSaved
    /// v1 vault: biometrics cannot upgrade it, the password is required once.
    case needsPassword
    /// iCloud is on, but the vault header could not be reached; upgrading offline could fork the vault.
    case cloudUnavailable
    /// Another device changed the vault header first.
    case headerConflict
    case passwordChangePending
}

enum PasswordPolicy {
    static func rejectionReason(_ password: String) -> String? {
        if password.count < 12 {
            return "Password must be at least 12 characters"
        }
        if Set(password).count < 4 {
            return "Password is too simple"
        }
        let banned: Set<String> = [
            "passwordpassword", "password1234", "123456789012", "qwertyuiopas",
            "qwerty123456", "open2faopen2fa", "iloveyou1234", "adminadmin12"
        ]
        if banned.contains(password.lowercased()) {
            return "Password is too common"
        }
        return nil
    }
}

final class CryptoService {
    private var key: Data
    /// Key of the pre-envelope (v1) scheme. Only used to read `cipherVersion == 1` records.
    private var legacyKey: Data?

    init(key: Data, legacyKey: Data? = nil) {
        self.key = key
        self.legacyKey = legacyKey
    }

    /// v1 only (KVC check, migration). There is no DEK, so the CryptoKit path fails closed.
    convenience init(legacyKey: Data) {
        self.init(key: Data(), legacyKey: legacyKey)
    }

    func wipe() {
        for index in key.indices { key[index] = 0 }
        key.removeAll()
        if var legacy = legacyKey {
            for index in legacy.indices { legacy[index] = 0 }
        }
        legacyKey = nil
    }

    static func randomBytes(_ count: Int) throws -> Data {
        try VaultCryptography.randomBytes(count)
    }

    static func generateSalt() throws -> String {
        try randomBytes(16).base64EncodedString()
    }

    static func saltData(stored: String, isBase64: Bool) -> Data? {
        VaultCryptography.saltData(stored: stored, isBase64: isBase64)
    }

    static func deriveKey(password: String, salt: Data, iterations: Int) async throws -> Data {
        try await VaultCryptography.deriveKey(password: password, salt: salt, iterations: iterations)
    }

    static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return false }
        var diff: UInt8 = 0
        for (left, right) in zip(lhs, rhs) {
            diff |= left ^ right
        }
        return diff == 0
    }

    // MARK: Records (nonce stored separately, ciphertext = body + tag)

    func encrypt(plaintext: Data, aad: Data? = nil) throws -> (iv: Data, ciphertext: Data) {
        try VaultCryptography.seal(plaintext: plaintext, key: key, aad: aad)
    }

    func decrypt(iv: Data, payload: Data, cipherVersion: Int, aad: Data? = nil) -> Data? {
        let readKey: Data
        if cipherVersion == KDFParams.legacy.cipherVersion {
            guard let legacyKey else { return nil }
            readKey = legacyKey
        } else {
            readKey = key
        }
        return VaultCryptography.open(iv: iv, payload: payload, key: readKey, cipherVersion: cipherVersion, aad: aad)
    }

    // MARK: v1 verification value

    func openKVC(iv: [UInt8], kvc: Data) -> Bool {
        guard let decrypted = decrypt(iv: Data(iv), payload: kvc, cipherVersion: 1) else { return false }
        return (try? JSONDecoder().decode(AccountData.self, from: decrypted)) != nil
    }

    // MARK: Key wrapping (nonce || ciphertext || tag)

    static func seal(_ plaintext: Data, key: Data, aad: Data) throws -> Data {
        let box = try CryptoKit.AES.GCM.seal(plaintext, using: SymmetricKey(data: key), authenticating: aad)
        guard let combined = box.combined else { throw CryptoError.encryptFailed }
        return combined
    }

    static func open(_ combined: Data, key: Data, aad: Data) -> Data? {
        guard let box = try? CryptoKit.AES.GCM.SealedBox(combined: combined) else { return nil }
        return try? CryptoKit.AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad)
    }

}
