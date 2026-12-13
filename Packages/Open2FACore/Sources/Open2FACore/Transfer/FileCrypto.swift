import Foundation
import CryptoKit
import CryptoSwift
import CommonCrypto
import Security

public struct KDFParams: Codable, Equatable, Sendable {
    public var version: Int
    public var iterations: Int
    public var cipherVersion: Int
    public var saltIsBase64: Bool

    public static let legacy = KDFParams(version: 1, iterations: 4096, cipherVersion: 1, saltIsBase64: false)
    public static let current = KDFParams(version: 2, iterations: 600_000, cipherVersion: 2, saltIsBase64: true)

    public init(version: Int, iterations: Int, cipherVersion: Int, saltIsBase64: Bool) {
        self.version = version
        self.iterations = iterations
        self.cipherVersion = cipherVersion
        self.saltIsBase64 = saltIsBase64
    }

    public static func isAllowed(_ params: KDFParams) -> Bool {
        (params.iterations == legacy.iterations || params.iterations == current.iterations)
            && (params.cipherVersion == 1 || params.cipherVersion == 2)
            && (params.version == 1 || params.version == 2)
    }
}

public enum VaultCryptoError: Error {
    case derivationFailed
    case randomFailed
    case encryptFailed
}

// Separate callers supply their established account, key-wrapping and backup AAD.
public enum VaultCryptography {
    /// Match the exact representation consumed by the KDF, including combining marks.
    public static func passwordsMatch(_ first: String, _ second: String) -> Bool {
        first.utf8.elementsEqual(second.utf8)
    }

    public static func randomBytes(_ count: Int) throws -> Data {
        guard count > 0 else { throw VaultCryptoError.randomFailed }
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let address = buffer.baseAddress else { return errSecAllocate }
            return SecRandomCopyBytes(kSecRandomDefault, count, address)
        }
        guard status == errSecSuccess else { throw VaultCryptoError.randomFailed }
        return data
    }

    public static func saltData(stored: String, isBase64: Bool) -> Data? {
        if isBase64 { return Data(base64Encoded: stored) }
        guard !stored.isEmpty else { return nil }
        return Data(stored.utf8)
    }

    public static func deriveKey(password: String, salt: Data, iterations: Int) async throws -> Data {
        let passwordBytes = Array(password.utf8)
        let saltBytes = [UInt8](salt)
        return try await Task.detached(priority: .userInitiated) {
            try deriveKeyBlocking(password: passwordBytes, salt: saltBytes, iterations: iterations)
        }.value
    }

    public static func seal(plaintext: Data, key: Data, aad: Data?) throws -> (iv: Data, ciphertext: Data) {
        let nonce = CryptoKit.AES.GCM.Nonce()
        let sealed: CryptoKit.AES.GCM.SealedBox
        if let aad {
            sealed = try CryptoKit.AES.GCM.seal(plaintext, using: SymmetricKey(data: key), nonce: nonce, authenticating: aad)
        } else {
            sealed = try CryptoKit.AES.GCM.seal(plaintext, using: SymmetricKey(data: key), nonce: nonce)
        }
        return (Data(nonce), sealed.ciphertext + sealed.tag)
    }

    public static func open(iv: Data, payload: Data, key: Data, cipherVersion: Int, aad: Data?) -> Data? {
        switch cipherVersion {
        case KDFParams.current.cipherVersion:
            return openCryptoKit(iv: iv, payload: payload, key: key, aad: aad)
        case KDFParams.legacy.cipherVersion:
            return openLegacyGCM(iv: iv, payload: payload, key: key)
        default:
            return nil
        }
    }

    private static func openCryptoKit(iv: Data, payload: Data, key: Data, aad: Data?) -> Data? {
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

    private static func openLegacyGCM(iv: Data, payload: Data, key: Data) -> Data? {
        guard key.count == 32, !iv.isEmpty else { return nil }
        do {
            let gcm = GCM(iv: [UInt8](iv), mode: .combined)
            let aes = try CryptoSwift.AES(key: [UInt8](key), blockMode: gcm, padding: .noPadding)
            return Data(try aes.decrypt([UInt8](payload)))
        } catch {
            return nil
        }
    }

    private static func deriveKeyBlocking(password: [UInt8], salt: [UInt8], iterations: Int) throws -> Data {
        guard !password.isEmpty, !salt.isEmpty, iterations > 0, let rounds = UInt32(exactly: iterations) else { throw VaultCryptoError.derivationFailed }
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
                        rounds,
                        derivedBuf.bindMemory(to: UInt8.self).baseAddress,
                        32
                    )
                }
            }
        }
        guard status == CCStatus(kCCSuccess) else { throw VaultCryptoError.derivationFailed }
        return derived
    }
}

// Internal name used by the backup reader.
typealias FileCrypto = VaultCryptography
