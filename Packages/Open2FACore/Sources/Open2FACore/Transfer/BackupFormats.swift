import Foundation

public struct ExportKDF: Codable, Equatable, Sendable {
    public let iterations: Int
    public let salt: String

    public init(iterations: Int, salt: String) {
        self.iterations = iterations
        self.salt = salt
    }
}

public struct PublicEncryptData: Hashable, Codable, Sendable {
    public enum RecordKeys: String, Sendable {
        case type = "PublicEncryptData"
        case salt
        case kvc
        case iv_kvc
        case kdfVersion
        case kdfIterations
        case cipherVersion
        case saltIsBase64
    }

    public let salt: String
    public let iv_kvc: [UInt8]
    public let kvc: Data
    public var kdfVersion: Int
    public var kdfIterations: Int
    public var cipherVersion: Int
    public var saltIsBase64: Bool

    enum CodingKeys: String, CodingKey {
        case salt, kvc, iv_kvc, kdfVersion, kdfIterations, cipherVersion, saltIsBase64
    }

    public var kdfParams: KDFParams {
        KDFParams(version: kdfVersion, iterations: kdfIterations, cipherVersion: cipherVersion, saltIsBase64: saltIsBase64)
    }

    public init(salt: String, iv_kvc: [UInt8], kvc: Data, params: KDFParams = .legacy) {
        self.salt = salt
        self.iv_kvc = iv_kvc
        self.kvc = kvc
        self.kdfVersion = params.version
        self.kdfIterations = params.iterations
        self.cipherVersion = params.cipherVersion
        self.saltIsBase64 = params.saltIsBase64
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        salt = try container.decode(String.self, forKey: .salt)
        iv_kvc = try container.decode([UInt8].self, forKey: .iv_kvc)
        kvc = try container.decode(Data.self, forKey: .kvc)
        kdfVersion = try container.decodeIfPresent(Int.self, forKey: .kdfVersion) ?? KDFParams.legacy.version
        kdfIterations = try container.decodeIfPresent(Int.self, forKey: .kdfIterations) ?? KDFParams.legacy.iterations
        cipherVersion = try container.decodeIfPresent(Int.self, forKey: .cipherVersion) ?? KDFParams.legacy.cipherVersion
        saltIsBase64 = try container.decodeIfPresent(Bool.self, forKey: .saltIsBase64) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(salt, forKey: .salt)
        try container.encode(kvc, forKey: .kvc)
        try container.encode(iv_kvc, forKey: .iv_kvc)
        try container.encode(kdfVersion, forKey: .kdfVersion)
        try container.encode(kdfIterations, forKey: .kdfIterations)
        try container.encode(cipherVersion, forKey: .cipherVersion)
        try container.encode(saltIsBase64, forKey: .saltIsBase64)
    }
}

public struct AccountsFileStruct: Codable, Sendable {
    public let core_version: String
    public let publicEncryptData: PublicEncryptData?
    public let exportKDF: ExportKDF?
    public let iv: [UInt8]
    public let accounts: Data?
    public let accountsCipherVersion: Int?

    public init(exportKDF: ExportKDF, iv: [UInt8], accounts: Data) {
        self.core_version = "8.0.0"
        self.publicEncryptData = nil
        self.exportKDF = exportKDF
        self.iv = iv
        self.accounts = accounts
        self.accountsCipherVersion = KDFParams.current.cipherVersion
    }
}

public struct CoreOpen2FA_AccountData: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let type: OTP_Type
    public let date: Date
    public var name: String
    public var issuer: String
    public var secret: String
    public var counter: UInt

    public init(id: UUID = UUID(), type: OTP_Type = .TOTP, date: Date = Date(), name: String, issuer: String = "", secret: String, counter: UInt = 0) {
        self.id = id
        self.type = type
        self.date = date
        self.name = name
        self.issuer = issuer
        self.secret = secret
        self.counter = counter
    }
}

extension AccountData {
    public init?(_ coreData: CoreOpen2FA_AccountData) {
        guard let secret = coreData.secret.base32DecodedData else { return nil }
        self.init(id: coreData.id.uuidString, type: coreData.type, name: coreData.name, issuer: coreData.issuer, secret: secret,
                  counter: coreData.counter, created: coreData.date)
    }
}

public struct CodesFile_legacy: Codable, Sendable {
    public var core_version: String
    public var IV: String
    public var passcheck: Data?
    public var codes: Data?

    public init(core_version: String, IV: String, passcheck: Data? = nil, codes: Data? = nil) {
        self.core_version = core_version
        self.IV = IV
        self.passcheck = passcheck
        self.codes = codes
    }
}
