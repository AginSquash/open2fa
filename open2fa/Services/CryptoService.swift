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

/// Why a synced v1 vault cannot be upgraded together with iCloud. The user can always continue without sync.
enum CloudUpgradeProblem: Equatable, Sendable {
    /// No network, signed out, out of quota or any other CloudKit failure.
    case unavailable
    /// Another device upgraded this vault and then changed its password.
    case passwordChanged
    /// iCloud holds a different, damaged or unsupported vault, or it changed during the upgrade.
    case mismatch

    init(_ error: Error) {
        switch error {
        case VaultUnlockError.wrongPassword: self = .passwordChanged
        case VaultUnlockError.headerConflict, VaultUnlockError.needsRecovery: self = .mismatch
        default: self = .unavailable
        }
    }
}

enum VaultUnlockError: Error {
    case wrongPassword
    case needsRecovery
    case weakPassword(PasswordPolicy.Rejection)
    case incompleteVault
    case cryptoFailure
    case keyNotSaved
    /// v1 vault: biometrics cannot upgrade it, the password is required once.
    case needsPassword
    /// iCloud is on, but the vault header could not be reached; upgrading offline could fork the vault.
    case cloudUnavailable
    /// Another device changed the vault header first.
    case headerConflict
    /// The password opens this v1 vault, but iCloud does not allow the shared upgrade.
    case cloudUpgrade(CloudUpgradeProblem)
    case passwordChangePending
}

struct PasswordEvaluation: Equatable, Sendable {
    let hasMinLength: Bool
    let hasEnoughUniqueChars: Bool
    let isNotCommon: Bool
    /// Strength level from 0 (empty) to 4 (strong).
    let strengthLevel: Int

    var isValid: Bool {
        hasMinLength && hasEnoughUniqueChars && isNotCommon
    }
}

enum PasswordPolicy {
    enum Rejection: Equatable, Sendable {
        case tooShort, tooSimple, tooCommon

        var message: String {
            switch self {
            case .tooShort: L10n.Password.tooShort
            case .tooSimple: L10n.Password.tooSimple
            case .tooCommon: L10n.Password.tooCommon
            }
        }
    }

    private static let banned: Set<String> = [
        "passwordpassword", "password1234", "123456789012", "qwertyuiopas",
        "qwerty123456", "open2faopen2fa", "iloveyou1234", "adminadmin12"
    ]

    static func evaluate(_ password: String) -> PasswordEvaluation {
        let count = password.count
        let uniqueCount = Set(password).count
        let hasMinLength = count >= 12
        let hasEnoughUniqueChars = uniqueCount >= 4
        let isNotCommon = !banned.contains(password.lowercased())

        let strengthLevel: Int
        if password.isEmpty {
            strengthLevel = 0
        } else if !isNotCommon || count < 8 || !hasEnoughUniqueChars {
            strengthLevel = 1
        } else if !hasMinLength {
            strengthLevel = 2
        } else {
            let classes = characterClassCount(in: password)
            if count >= 16 || (count >= 14 && uniqueCount >= 8) || (uniqueCount >= 10 && classes >= 3) {
                strengthLevel = 4
            } else {
                strengthLevel = 3
            }
        }

        return PasswordEvaluation(
            hasMinLength: hasMinLength,
            hasEnoughUniqueChars: hasEnoughUniqueChars,
            isNotCommon: isNotCommon,
            strengthLevel: strengthLevel
        )
    }

    static func rejectionReason(_ password: String) -> Rejection? {
        let result = evaluate(password)
        if !result.hasMinLength {
            return .tooShort
        }
        if !result.hasEnoughUniqueChars {
            return .tooSimple
        }
        if !result.isNotCommon {
            return .tooCommon
        }
        return nil
    }

    private static func characterClassCount(in password: String) -> Int {
        var hasLower = false
        var hasUpper = false
        var hasDigit = false
        var hasSymbol = false
        for scalar in password.unicodeScalars {
            if CharacterSet.lowercaseLetters.contains(scalar) {
                hasLower = true
            } else if CharacterSet.uppercaseLetters.contains(scalar) {
                hasUpper = true
            } else if CharacterSet.decimalDigits.contains(scalar) {
                hasDigit = true
            } else {
                hasSymbol = true
            }
        }
        return [hasLower, hasUpper, hasDigit, hasSymbol].filter { $0 }.count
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
