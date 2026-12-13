import Foundation

public struct OTPAuthURL: Equatable {
    public enum ParseError: Error, Equatable, LocalizedError {
        case notOTPAuth
        case missingSecret
        case invalidParameter(String)
        case unsupportedSteamExport
        case ambiguousLabel

        public var errorDescription: String? {
            switch self {
            case .notOTPAuth:
                return String(localized: "This is not an otpauth link")
            case .missingSecret:
                return String(localized: "The link has no secret")
            case .ambiguousLabel:
                return String(localized: "The QR code would change the name or issuer. Edit the label or use an encrypted backup.")
            case .unsupportedSteamExport:
                return String(localized: "Use an Open2FA backup to export Steam Guard accounts.")
            case .invalidParameter(let name):
                return String(format: String(localized: "Invalid parameter: %@"), name)
            }
        }
    }

    public var name: String
    public var issuer: String
    public var secret: String
    public var digits: Int
    public var period: Int
    public var algorithm: OTPHashAlgorithm
    public var type: OTP_Type
    public var counter: UInt
    public var steam: Bool

    public init(name: String, issuer: String, secret: String, digits: Int = 6, period: Int = 30, algorithm: OTPHashAlgorithm = .sha1,
                type: OTP_Type = .TOTP, counter: UInt = 0, steam: Bool = false) {
        self.name = name
        self.issuer = issuer
        self.secret = secret
        self.digits = digits
        self.period = period
        self.algorithm = algorithm
        self.type = type
        self.counter = counter
        self.steam = steam
    }

    public init(string: String) throws {
        guard let components = URLComponents(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "otpauth" else { throw ParseError.notOTPAuth }
        switch components.host?.lowercased() {
        case "totp", "hotp": break
        default: throw ParseError.notOTPAuth
        }
        let type: OTP_Type = components.host?.lowercased() == "hotp" ? .HOTP : .TOTP

        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            let key = item.name.lowercased()
            guard ["secret", "issuer", "digits", "period", "algorithm", "counter"].contains(key) else { continue }
            guard query[key] == nil, let value = item.value else { throw ParseError.invalidParameter(key) }
            query[key] = value
        }
        guard let rawSecret = query["secret"] else { throw ParseError.missingSecret }
        let secret = rawSecret.filter { !$0.isWhitespace }
        guard !secret.isEmpty else { throw ParseError.missingSecret }

        var label = components.path
        if label.hasPrefix("/") { label.removeFirst() }
        var labelIssuer = ""
        var account = label
        if let explicit = query["issuer"], !explicit.isEmpty, label.hasPrefix(explicit + ":") {
            labelIssuer = explicit
            account = String(label.dropFirst(explicit.count + 1)).trimmingCharacters(in: .whitespaces)
        } else if let colon = label.firstIndex(of: ":") {
            labelIssuer = String(label[..<colon]).trimmingCharacters(in: .whitespaces)
            account = String(label[label.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }

        var digits = 6
        if let value = query["digits"] {
            guard let parsed = Int(value) else { throw ParseError.invalidParameter("digits") }
            digits = parsed
        }
        var period = 30
        if let value = query["period"] {
            guard let parsed = Int(value) else { throw ParseError.invalidParameter("period") }
            period = parsed
        }
        var algorithm = OTPHashAlgorithm.sha1
        if let value = query["algorithm"] {
            guard let parsed = OTPHashAlgorithm(rawValue: value.lowercased()) else { throw ParseError.invalidParameter("algorithm") }
            algorithm = parsed
        }
        var counter: UInt = 0
        if type == .HOTP, let value = query["counter"] {
            guard let parsed = UInt(value) else { throw ParseError.invalidParameter("counter") }
            counter = parsed
        }
        let issuer = query["issuer"] ?? labelIssuer
        let steam = type == .TOTP && issuer.lowercased() == "steam"

        self.init(name: account.isEmpty ? labelIssuer : account,
                  issuer: issuer,
                  secret: secret, digits: digits, period: period, algorithm: algorithm,
                  type: type, counter: counter, steam: steam)
        _ = try self.account()
        self.secret = secret.uppercased()
    }

    public func account() throws -> AccountData {
        guard let decoded = secret.base32DecodedData else { throw ParseError.invalidParameter("secret") }
        let account = AccountData(type: type, name: name, issuer: issuer, secret: decoded,
                                  counter: counter, digits: digits, period: period, algorithm: algorithm, steam: steam)
        try account.validateOTP()
        return account
    }

    public var uri: String {
        get throws {
            guard !steam, type != .TOTP || issuer.lowercased() != "steam" else { throw ParseError.unsupportedSteamExport }
            _ = try account()
            var components = URLComponents()
            components.scheme = "otpauth"
            components.host = type == .HOTP ? "hotp" : "totp"
            components.path = "/" + (issuer.isEmpty ? name : "\(issuer):\(name)")
            var items = [URLQueryItem(name: "secret", value: secret)]
            if !issuer.isEmpty { items.append(URLQueryItem(name: "issuer", value: issuer)) }
            if digits != 6 { items.append(URLQueryItem(name: "digits", value: String(digits))) }
            if period != 30 { items.append(URLQueryItem(name: "period", value: String(period))) }
            if algorithm != .sha1 { items.append(URLQueryItem(name: "algorithm", value: algorithm.rawValue.uppercased())) }
            if type == .HOTP { items.append(URLQueryItem(name: "counter", value: String(counter))) }
            components.queryItems = items
            guard let uri = components.string else { throw ParseError.notOTPAuth }
            let restored = try Self(string: uri)
            guard restored.name == name, restored.issuer == issuer else { throw ParseError.ambiguousLabel }
            return uri
        }
    }
}
