//
//  AccountData.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 27.04.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//
import Foundation

// MARK: - AccountData
struct AccountData: Codable, Identifiable, Sendable {
    let id: String
    let type: OTP_Type
    var name: String
    var issuer: String
    var secret: Data
    var counter: UInt = 0
    var creation_date: Date
    var modified_date: Date
    /// Defaults match records written before these fields existed.
    var digits: Int = 6
    var period: Int = 30
    var algorithm: OTPHashAlgorithm = .sha1
    /// Manual order. Favorites sort above this.
    var sortOrder: Int = 0
    var isFavorite: Bool = false
    var tags: [String] = []
    /// Steam Guard: 5 characters from Steam's alphabet, still a 30-second TOTP.
    var steam: Bool = false
}

enum OTPHashAlgorithm: String, Codable, Sendable, CaseIterable {
    case sha1, sha256, sha512
}

extension AccountData {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decode(OTP_Type.self, forKey: .type)
        name = try c.decode(String.self, forKey: .name)
        issuer = try c.decode(String.self, forKey: .issuer)
        secret = try c.decode(Data.self, forKey: .secret)
        counter = try c.decodeIfPresent(UInt.self, forKey: .counter) ?? 0
        creation_date = try c.decode(Date.self, forKey: .creation_date)
        modified_date = try c.decode(Date.self, forKey: .modified_date)
        digits = try c.decodeIfPresent(Int.self, forKey: .digits) ?? 6
        period = try c.decodeIfPresent(Int.self, forKey: .period) ?? 30
        algorithm = try c.decodeIfPresent(OTPHashAlgorithm.self, forKey: .algorithm) ?? .sha1
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        steam = try c.decodeIfPresent(Bool.self, forKey: .steam) ?? false
    }

    /// Code valid at `date`. HOTP uses the stored counter. Nil for unsupported parameters.
    func code(at date: Date) -> String? {
        if steam { return OTPCode.steam(secret: secret, time: date) }
        switch type {
        case .TOTP:
            return OTPCode.totp(secret: secret, time: date, period: period, digits: digits, algorithm: algorithm)
        case .HOTP:
            return OTPCode.hotp(secret: secret, counter: UInt64(counter), digits: digits, algorithm: algorithm)
        }
    }

    /// The code for the following step, shown only in the last few seconds.
    func upcomingCode(at date: Date) -> String? {
        guard type == .TOTP else { return nil }
        let remain = Double(max(period, 1)) - date.timeIntervalSince1970.truncatingRemainder(dividingBy: Double(max(period, 1)))
        guard remain < 5 else { return nil }
        return code(at: date.addingTimeInterval(Double(max(period, 1))))
    }

    func counter(at date: Date) -> Int { Int(date.timeIntervalSince1970) / max(period, 1) }
}

extension AccountData: Comparable {
    static func < (lhs: AccountData, rhs: AccountData) -> Bool {
        if lhs.isFavorite != rhs.isFavorite { return lhs.isFavorite }
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.creation_date < rhs.creation_date
    }
}

extension AccountData {
    init(id: String = NSUUID().uuidString, type: OTP_Type = .TOTP, name: String, issuer: String, secret: Data,
         counter: UInt = 0, created: Date = Date(), digits: Int = 6, period: Int = 30, algorithm: OTPHashAlgorithm = .sha1,
         sortOrder: Int = 0, isFavorite: Bool = false, tags: [String] = [], steam: Bool = false) {
        self.id = id
        self.type = type
        self.name = name
        self.issuer = issuer
        self.secret = secret
        self.counter = counter
        self.creation_date = created
        self.modified_date = created
        self.digits = digits
        self.period = period
        self.algorithm = algorithm
        self.sortOrder = sortOrder
        self.isFavorite = isFavorite
        self.tags = tags
        self.steam = steam
    }

    init?(record: AccountRecord, cm: CryptoService) {
        guard record.isLive else { return nil }
        guard let decrypted = cm.decrypt(iv: record.iv, payload: record.accountData, cipherVersion: record.cipherVersion, aad: Data(record.id.utf8)),
              let decoded = try? JSONDecoder().decode(AccountData.self, from: decrypted) else { return nil }
        self = decoded
    }

    func sameIdentity(as other: AccountData) -> Bool {
        secret == other.secret && issuer == other.issuer && name == other.name
    }
}
