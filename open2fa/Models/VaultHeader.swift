//
//  VaultHeader.swift
//  open2fa
//
//  Envelope header: the data key (DEK) never changes, the password only wraps it.
//

import Foundation
import CloudKit
import RealmSwift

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

    static let wrapAAD = Data("open2fa.vault.dek.v2".utf8)
    static let legacyAAD = Data("open2fa.vault.legacy.v2".utf8)
    static let checkAAD = Data("open2fa.vault.check.v2".utf8)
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

// MARK: - Realm (local only, never synced by IceCream)

class VaultHeaderObject: Object {
    static let singletonID = "header"

    @Persisted(primaryKey: true) var id = "header"
    @Persisted var payload = Data()
}
