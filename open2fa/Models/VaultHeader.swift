//
//  VaultHeader.swift
//  open2fa
//
//  Envelope header: the data key (DEK) never changes, the password only wraps it.
//

import Foundation
import CloudKit
import CryptoKit

struct VaultHeader: Codable, Equatable, Sendable {
    static let currentFormat = 2
    static let iterationsAllowed: Set<Int> = [600_000]

    var formatVersion: Int = VaultHeader.currentFormat
    /// Oldest app format that can still read this vault.
    var minReaderVersion: Int = VaultHeader.currentFormat
    var iterations: Int
    var salt: Data
    /// DEK sealed with KEK = PBKDF2(password, salt). nonce || ciphertext || tag
    var wrappedDEK: Data
    /// v1 key sealed with DEK. Lets any unlocked device read v1 records produced by old clients.
    var legacyWrapped: Data?
    /// Constant sealed with DEK: verifies a DEK that came from the Keychain.
    var dekCheck: Data
    var revision: Int = 1
    /// HMAC-SHA256 under a key derived from the DEK over every other field (`authenticatedBytes`).
    /// Missing on headers written before it existed; added on the next password unlock.
    var authenticator: Data? = nil

    static let wrapAAD = Data("open2fa.vault.dek.v2".utf8)
    static let legacyAAD = Data("open2fa.vault.legacy.v2".utf8)
    static let checkAAD = Data("open2fa.vault.check.v2".utf8)
    static let authenticatorDomain = Data("open2fa.vault.header.auth.v2".utf8)
    private static let checkPlain = Data("open2fa-dek-check".utf8)

    var isSupported: Bool {
        formatVersion <= Self.currentFormat && minReaderVersion <= Self.currentFormat
            && Self.iterationsAllowed.contains(iterations)
    }

    func unwrapDEK(kek: Data) -> Data? {
        CryptoService.open(wrappedDEK, key: kek, aad: Self.wrapAAD)
    }

    func unwrapLegacyKey(dek: Data) -> Data? {
        guard let legacyWrapped else { return nil }
        return CryptoService.open(legacyWrapped, key: dek, aad: Self.legacyAAD)
    }

    func dekMatches(_ dek: Data) -> Bool {
        CryptoService.open(dekCheck, key: dek, aad: Self.checkAAD) == Self.checkPlain
    }

    static func makeCheck(dek: Data) throws -> Data {
        try CryptoService.seal(checkPlain, key: dek, aad: checkAAD)
    }

    static func makeWrappedDEK(_ dek: Data, kek: Data) throws -> Data {
        try CryptoService.seal(dek, key: kek, aad: wrapAAD)
    }

    // MARK: Authenticator

    /// Canonical encoding of everything except `authenticator`: domain, then fixed-width
    /// big-endian integers and length-prefixed byte strings, with a presence byte for optionals.
    func authenticatedBytes() -> Data {
        var out = Self.authenticatorDomain
        func int(_ value: Int) {
            withUnsafeBytes(of: Int64(value).bigEndian) { out.append(contentsOf: $0) }
        }
        func bytes(_ value: Data?) {
            guard let value else { out.append(0); return }
            out.append(1)
            int(value.count)
            out.append(value)
        }
        int(formatVersion)
        int(minReaderVersion)
        int(iterations)
        bytes(salt)
        bytes(wrappedDEK)
        bytes(legacyWrapped)
        bytes(dekCheck)
        int(revision)
        return out
    }

    private static func authenticatorKey(dek: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: dek), info: authenticatorDomain, outputByteCount: 32)
    }

    /// Call after every other field is final: any later change invalidates it.
    mutating func authenticate(dek: Data) {
        let code = HMAC<SHA256>.authenticationCode(for: authenticatedBytes(), using: Self.authenticatorKey(dek: dek))
        authenticator = Data(code)
    }

    /// The authenticator is present, valid under this DEK, and the header wraps this DEK.
    func isAuthentic(dek: Data) -> Bool {
        guard let authenticator, dekMatches(dek) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(authenticator, authenticating: authenticatedBytes(),
                                                     using: Self.authenticatorKey(dek: dek))
    }

    /// Unsigned v2 headers can be upgraded after password verification. An existing tag must verify.
    func validate(dek: Data) throws {
        guard isSupported, revision > 0, dek.count == 32, dekMatches(dek),
              authenticator == nil || isAuthentic(dek: dek),
              legacyWrapped == nil || unwrapLegacyKey(dek: dek)?.count == 32 else {
            throw VaultUnlockError.needsRecovery
        }
    }

    var withoutAuthenticator: VaultHeader {
        var copy = self
        copy.authenticator = nil
        return copy
    }

    static func makeLegacyWrapped(_ legacyKey: Data, dek: Data) throws -> Data {
        try CryptoService.seal(legacyKey, key: dek, aad: legacyAAD)
    }
}

// MARK: - CloudKit

extension VaultHeader {
    static let recordType = "VaultHeader"
    static let recordName = "vaultHeader"
    private enum Keys { static let payload = "payload"; static let revision = "revision" }

    init?(record: CKRecord) {
        guard let data = record[Keys.payload] as? Data,
              let header = try? JSONDecoder().decode(VaultHeader.self, from: data),
              header.isSupported else { return nil }
        self = header
    }

    func fill(_ record: CKRecord) throws {
        record[Keys.payload] = try JSONEncoder().encode(self)
        record[Keys.revision] = revision as NSNumber
    }
}

