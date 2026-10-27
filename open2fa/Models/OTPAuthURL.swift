//
//  OTPAuthURL.swift
//  open2fa
//
//  Parser for otpauth://totp/... key URIs (Google Authenticator "Key URI format").
//

import Foundation

struct OTPAuthURL: Equatable {
    enum ParseError: Error, Equatable, LocalizedError {
        case notOTPAuth
        case missingSecret
        case invalidParameter(String)

        var errorDescription: String? {
            switch self {
            case .notOTPAuth:
                return String(localized: "This is not an otpauth link")
            case .missingSecret:
                return String(localized: "The link has no secret")
            case .invalidParameter(let name):
                return String(format: String(localized: "Invalid parameter: %@"), name)
            }
        }
    }

    var name: String
    var issuer: String
    /// Base32 as written in the URI (spaces removed, upper-cased).
    var secret: String
    var digits: Int = 6
    var period: Int = 30
    var algorithm: OTPHashAlgorithm = .sha1
    var type: OTP_Type = .TOTP
    var counter: UInt = 0
    var steam: Bool = false

    init(name: String, issuer: String, secret: String, digits: Int = 6, period: Int = 30, algorithm: OTPHashAlgorithm = .sha1,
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

    init(string: String) throws {
        guard let components = URLComponents(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "otpauth" else { throw ParseError.notOTPAuth }
        switch components.host?.lowercased() {
        case "totp": break
        case "hotp": break
        default: throw ParseError.notOTPAuth
        }
        let type: OTP_Type = components.host?.lowercased() == "hotp" ? .HOTP : .TOTP

        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value { query[item.name.lowercased()] = value }
        }
        guard let rawSecret = query["secret"] else { throw ParseError.missingSecret }
        let secret = rawSecret.filter { !$0.isWhitespace }.uppercased()
        guard !secret.isEmpty else { throw ParseError.missingSecret }

        // Label is "Issuer:Account" or "Account"; `path` is already percent-decoded.
        var label = components.path
        if label.hasPrefix("/") { label.removeFirst() }
        var labelIssuer = ""
        var account = label
        if let colon = label.firstIndex(of: ":") {
            labelIssuer = String(label[..<colon]).trimmingCharacters(in: .whitespaces)
            account = String(label[label.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }

        var digits = 6
        if let value = query["digits"] {
            guard let parsed = Int(value), (6...8).contains(parsed) else { throw ParseError.invalidParameter("digits") }
            digits = parsed
        }
        var period = 30
        if let value = query["period"] {
            guard let parsed = Int(value), (1...300).contains(parsed) else { throw ParseError.invalidParameter("period") }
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
        let steam = issuer.lowercased() == "steam"

        self.init(name: account.isEmpty ? labelIssuer : account,
                  issuer: issuer,
                  secret: secret, digits: digits, period: period, algorithm: algorithm,
                  type: type, counter: counter, steam: steam)
    }

    /// Key URI for QR export.
    var uri: String {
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
        return components.string ?? ""
    }
}
