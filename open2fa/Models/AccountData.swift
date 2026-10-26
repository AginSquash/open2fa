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
    }

    /// Code valid at `date`. HOTP uses the stored counter. Nil for unsupported parameters.
    func code(at date: Date) -> String? {
        switch type {
        case .TOTP:
            return OTPCode.totp(secret: secret, time: date, period: period, digits: digits, algorithm: algorithm)
        case .HOTP:
            return OTPCode.hotp(secret: secret, counter: UInt64(counter), digits: digits, algorithm: algorithm)
        }
    }

    func counter(at date: Date) -> Int { Int(date.timeIntervalSince1970) / max(period, 1) }
}

extension AccountData: Comparable {
    static func < (lhs: AccountData, rhs: AccountData) -> Bool {
        return lhs.creation_date < rhs.creation_date
    }
}

extension AccountData {
    init(id: String = NSUUID().uuidString, type: OTP_Type = .TOTP, name: String, issuer: String, secret: Data,
         counter: UInt = 0, created: Date = Date(), digits: Int = 6, period: Int = 30, algorithm: OTPHashAlgorithm = .sha1) {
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
    }
    
    init?(_ object: AccountObject, cm: CryptoService) {
        guard let data = object.account_data, !data.isEmpty else { return nil }
        guard let decrypted = cm.decrypt(iv: object.iv, payload: data, cipherVersion: object.cipherVersion, aad: Data(object.id.utf8)),
              let decoded = try? JSONDecoder().decode(AccountData.self, from: decrypted) else { return nil }
        self = decoded
    }
}
