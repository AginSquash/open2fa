//
//  AccountData.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 27.04.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//
import Foundation
import SwiftOTP

// MARK: - AccountData
struct AccountData: Codable, Identifiable {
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

    /// Code valid at `date`, or nil for unsupported parameters.
    func code(at date: Date) -> String? {
        guard type == .TOTP, (6...8).contains(digits), period > 0 else { return nil }
        let hash: OTPAlgorithm
        switch algorithm {
        case .sha1: hash = .sha1
        case .sha256: hash = .sha256
        case .sha512: hash = .sha512
        }
        return TOTP(secret: secret, digits: digits, timeInterval: period, algorithm: hash)?.generate(time: date)
    }

    func counter(at date: Date) -> Int { Int(date.timeIntervalSince1970) / max(period, 1) }
}

extension AccountData: Comparable {
    static func < (lhs: AccountData, rhs: AccountData) -> Bool {
        return lhs.creation_date < rhs.creation_date
    }
}

extension AccountData {
    init(name: String, issuer: String, secret: Data, digits: Int = 6, period: Int = 30, algorithm: OTPHashAlgorithm = .sha1) {
        self.digits = digits
        self.period = period
        self.algorithm = algorithm
        self.id = NSUUID().uuidString
        self.type = .TOTP
        self.name = name
        self.issuer = issuer
        self.secret = secret
        self.counter = 0
        self.creation_date = Date()
        self.modified_date = self.creation_date
    }
    
    init?(_ object: AccountObject, cm: CryptoService) {
        guard let data = object.account_data, !data.isEmpty else { return nil }
        guard let decrypted = cm.decrypt(iv: object.iv, payload: data, cipherVersion: object.cipherVersion, aad: Data(object.id.utf8)),
              let decoded = try? JSONDecoder().decode(AccountData.self, from: decrypted) else { return nil }
        self = decoded
    }
}
