//
//  CryptoHandler.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 22.04.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation
import CryptoKit
import CryptoSwift
import CommonCrypto
import Security

enum CryptoError: Error {
    case derivationFailed
    case randomFailed
    case encryptFailed
}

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
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let address = buffer.baseAddress else { return errSecAllocate }
            return SecRandomCopyBytes(kSecRandomDefault, count, address)
        }
        guard status == errSecSuccess else { throw CryptoError.randomFailed }
        return data
    }

    static func generateSalt() throws -> String {
        try randomBytes(16).base64EncodedString()
    }

    static func saltData(stored: String, isBase64: Bool) -> Data? {
        if isBase64 {
            return Data(base64Encoded: stored)
        }
        guard !stored.isEmpty else { return nil }
        return Data(stored.utf8)
    }

    static func deriveKey(password: String, salt: Data, iterations: Int) async throws -> Data {
        let passwordBytes = Array(password.utf8)
        let saltBytes = [UInt8](salt)
        return try await Task.detached(priority: .userInitiated) {
            try deriveKeyBlocking(password: passwordBytes, salt: saltBytes, iterations: iterations)
        }.value
    }

    static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return false }
        var diff: UInt8 = 0
        for index in 0..<lhs.count {
            diff |= lhs[index] ^ rhs[index]
        }
        return diff == 0
    }

    // MARK: Records (nonce stored separately, ciphertext = body + tag)

    func encrypt(plaintext: Data, aad: Data? = nil) throws -> (iv: Data, ciphertext: Data) {
        let nonce = CryptoKit.AES.GCM.Nonce()
        let sealed: CryptoKit.AES.GCM.SealedBox
        if let aad {
            sealed = try CryptoKit.AES.GCM.seal(plaintext, using: SymmetricKey(data: key), nonce: nonce, authenticating: aad)
        } else {
            sealed = try CryptoKit.AES.GCM.seal(plaintext, using: SymmetricKey(data: key), nonce: nonce)
        }
        return (Data(nonce), sealed.ciphertext + sealed.tag)
    }

    func decrypt(iv: Data, payload: Data, cipherVersion: Int, aad: Data? = nil) -> Data? {
        if cipherVersion >= KDFParams.current.cipherVersion {
            return decryptCryptoKit(iv: iv, payload: payload, aad: aad)
        }
        return decryptLegacy(iv: iv, payload: payload)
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

    private func decryptCryptoKit(iv: Data, payload: Data, aad: Data?) -> Data? {
        guard payload.count > 16, iv.count == 12 else { return nil }
        let ciphertext = payload.prefix(payload.count - 16)
        let tag = payload.suffix(16)
        do {
            let nonce = try CryptoKit.AES.GCM.Nonce(data: iv)
            let box = try CryptoKit.AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            if let aad {
                return try CryptoKit.AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad)
            }
            return try CryptoKit.AES.GCM.open(box, using: SymmetricKey(data: key))
        } catch {
            return nil
        }
    }

    /// Never falls back to the DEK: without a v1 key, v1 records do not open.
    private func decryptLegacy(iv: Data, payload: Data) -> Data? {
        guard let legacy = legacyKey, legacy.count == 32, !iv.isEmpty else { return nil }
        do {
            let gcm = GCM(iv: [UInt8](iv), mode: .combined)
            let aes = try AES(key: [UInt8](legacy), blockMode: gcm, padding: .noPadding)
            let decrypted = try aes.decrypt([UInt8](payload))
            return Data(decrypted)
        } catch {
            return nil
        }
    }

    private static func deriveKeyBlocking(password: [UInt8], salt: [UInt8], iterations: Int) throws -> Data {
        guard !password.isEmpty, !salt.isEmpty, iterations > 0 else { throw CryptoError.derivationFailed }
        var derived = Data(count: 32)
        let status: CCStatus = derived.withUnsafeMutableBytes { derivedBuf in
            password.withUnsafeBytes { passBuf in
                salt.withUnsafeBytes { saltBuf in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passBuf.bindMemory(to: Int8.self).baseAddress,
                        password.count,
                        saltBuf.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        derivedBuf.bindMemory(to: UInt8.self).baseAddress,
                        32
                    )
                }
            }
        }
        guard status == CCStatus(kCCSuccess) else { throw CryptoError.derivationFailed }
        return derived
    }
}
