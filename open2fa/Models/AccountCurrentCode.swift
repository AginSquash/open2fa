//
//  AccountCurrentCode.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 27.04.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation

// MARK: - OTP_Type
public enum OTP_Type: Codable, Sendable {
    case TOTP
    case HOTP
}

// MARK: - AccountCurrentCode
struct AccountCurrentCode: Identifiable, Hashable, Sendable {
    let id: String
    let type: OTP_Type
    let name: String
    let issuer: String
    /// Nil when the account type is not supported yet (HOTP). The row stays visible so it can be deleted.
    let currentCode: String?
    let creation_date: Date
    var period: Int = 30
    var digits: Int = 6
    var algorithm: OTPHashAlgorithm = .sha1
    /// TOTP time step the code belongs to.
    var counter: Int = 0
}

extension AccountCurrentCode: Comparable {
    static func < (lhs: AccountCurrentCode, rhs: AccountCurrentCode) -> Bool {
        return lhs.creation_date < rhs.creation_date
    }
}

extension AccountCurrentCode {
    init(_ accountData: AccountData, currentCode: String?) {
        self.id = accountData.id
        self.type = accountData.type
        self.name = accountData.name
        self.issuer = accountData.issuer
        self.creation_date = accountData.creation_date
        self.currentCode = currentCode
        self.period = accountData.period
        self.digits = accountData.digits
        self.algorithm = accountData.algorithm
        self.counter = accountData.counter(at: Date())
    }

    /// Seconds left in the current step, fractional (drives the ring).
    func remaining(at date: Date) -> Double {
        let p = Double(max(period, 1))
        return p - date.timeIntervalSince1970.truncatingRemainder(dividingBy: p)
    }
}
