//
//  AccountCurrentCode.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 27.04.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation

// MARK: - AccountCurrentCode
struct AccountCurrentCode: Identifiable, Hashable, Sendable {
    let id: String
    let type: OTP_Type
    let name: String
    let issuer: String
    /// Empty when the OTP parameters or time do not yield a code.
    let currentCode: String?
    let creation_date: Date
    /// Keep the user's TOTP setting even while Steam uses its fixed 30-second clock.
    let configuredPeriod: Int
    var period: Int = 30
    var digits: Int = 6
    var algorithm: OTPHashAlgorithm = .sha1
    /// TOTP time step the code belongs to.
    var counter: Int = 0
    var isFavorite: Bool = false
    var tags: [String] = []
    var steam: Bool = false
    var upcomingCode: String?
    /// HOTP counter stored on the account. TOTP uses `counter` as the time step.
    var hotpCounter: UInt = 0
    /// Optional custom icon identifier chosen by the user.
    var icon: String? = nil
    var source: AccountRecord?
}

extension AccountCurrentCode: Comparable {
    static func < (lhs: AccountCurrentCode, rhs: AccountCurrentCode) -> Bool {
        if lhs.isFavorite != rhs.isFavorite { return lhs.isFavorite }
        return lhs.creation_date < rhs.creation_date
    }
}

extension AccountCurrentCode {
    init(_ accountData: AccountData, currentCode: String?, now: Date = Date()) {
        self.init(accountData, currentCode: currentCode, now: now, upcomingCode: accountData.upcomingCode(at: now))
    }

    init(_ accountData: AccountData, currentCode: String?, now: Date, upcomingCode: String?) {
        self.id = accountData.id
        self.type = accountData.type
        self.name = accountData.name
        self.issuer = accountData.issuer
        self.creation_date = accountData.creation_date
        self.currentCode = currentCode
        self.configuredPeriod = accountData.period
        self.period = accountData.effectivePeriod
        self.digits = accountData.digits
        self.algorithm = accountData.algorithm
        self.counter = accountData.counter(at: now)
        self.isFavorite = accountData.isFavorite
        self.tags = accountData.tags
        self.steam = accountData.steam
        self.hotpCounter = accountData.counter
        self.upcomingCode = upcomingCode
        self.icon = accountData.icon
    }

    /// Seconds left in the current step, fractional (drives the ring).
    func remaining(at date: Date) -> Double {
        let p = Double(max(period, 1))
        let seconds = date.timeIntervalSince1970
        guard seconds >= 0, seconds.isFinite else { return 0 }
        return p - seconds.truncatingRemainder(dividingBy: p)
    }
}
