import Foundation

public struct AccountData: Codable, Identifiable, Sendable {
    public let id: String
    public let type: OTP_Type
    public var name: String
    public var issuer: String
    public var secret: Data
    public var counter: UInt = 0
    public var creation_date: Date
    public var modified_date: Date
    public var digits: Int = 6
    public var period: Int = 30
    public var algorithm: OTPHashAlgorithm = .sha1
    public var sortOrder: Int = 0
    public var isFavorite: Bool = false
    public var tags: [String] = []
    public var steam: Bool = false
    public var icon: String? = nil

    public init(id: String = UUID().uuidString, type: OTP_Type = .TOTP, name: String, issuer: String, secret: Data,
                counter: UInt = 0, created: Date = Date(), digits: Int = 6, period: Int = 30, algorithm: OTPHashAlgorithm = .sha1,
                sortOrder: Int = 0, isFavorite: Bool = false, tags: [String] = [], steam: Bool = false, icon: String? = nil) {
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
        self.icon = icon
    }

    public init(from decoder: Decoder) throws {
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
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
    }

    public var effectivePeriod: Int { steam ? 30 : period }

    public func code(at date: Date) -> String? {
        if steam { return OTPCode.steam(secret: secret, time: date) }
        switch type {
        case .TOTP:
            return OTPCode.totp(secret: secret, time: date, period: period, digits: digits, algorithm: algorithm)
        case .HOTP:
            return OTPCode.hotp(secret: secret, counter: UInt64(counter), digits: digits, algorithm: algorithm)
        }
    }

    public func upcomingCode(at date: Date) -> String? {
        guard type == .TOTP, OTPCode.movingFactor(at: date, period: effectivePeriod) != nil else { return nil }
        let step = Double(effectivePeriod)
        let remain = step - date.timeIntervalSince1970.truncatingRemainder(dividingBy: step)
        guard remain < 5 else { return nil }
        return code(at: date.addingTimeInterval(step))
    }

    public func counter(at date: Date) -> Int {
        guard let step = OTPCode.movingFactor(at: date, period: max(effectivePeriod, 1)) else { return 0 }
        return Int(exactly: step) ?? 0
    }

    public func sameIdentity(as other: AccountData) -> Bool {
        secret == other.secret && issuer == other.issuer && name == other.name
    }
}

extension AccountData: Comparable {
    public static func < (lhs: AccountData, rhs: AccountData) -> Bool {
        if lhs.isFavorite != rhs.isFavorite { return lhs.isFavorite }
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.creation_date < rhs.creation_date
    }
}
