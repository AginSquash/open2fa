import Foundation
import AuthenticationServices
import UniformTypeIdentifiers
import CoreFoundation

/// Importers for other authenticators. Encrypted exports are rejected; the user exports them in the clear first.
enum ForeignBackup {
    static let fileTypes: [UTType] = [.json, .plainText] + [UTType(filenameExtension: "2fas", conformingTo: .data)].compactMap { $0 }

    static func accounts(from data: Data) throws -> [AccountData] {
        if let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.contains("otpauth://") && !trimmed.hasPrefix("{") && !trimmed.hasPrefix("[") {
                return try otpauthList(trimmed)
            }
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) else { throw TransferError.wrongFormat }
        if let object = json as? [String: Any] {
            if object["db"] != nil { return try aegis(object) }
            if object["services"] != nil { return try twoFAS(object) }
            if object["items"] != nil { return try bitwarden(object) }
            if let codes = object["codes"] as? [[String: Any]] { return try genericEntries(codes) }
        }
        if let array = json as? [[String: Any]] {
            if array.first?["kind"] != nil { return try raivo(array) }
            if array.first?["secret"] != nil { return try andOTP(array) }
            return try genericEntries(array)
        }
        throw TransferError.wrongFormat
    }

    private static func otpauthList(_ text: String) throws -> [AccountData] {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        var accounts: [AccountData] = []
        for line in lines where line.contains("otpauth://") {
            let url = try OTPAuthURL(string: line)
            accounts.append(try url.account())
        }
        guard !accounts.isEmpty else { throw TransferError.nothingToImport }
        return accounts
    }

    private static func aegis(_ object: [String: Any]) throws -> [AccountData] {
        if let header = object["header"] as? [String: Any], header["slots"] is [Any], (header["slots"] as? [Any])?.isEmpty == false {
            throw TransferError.wrongFormat
        }
        guard let db = object["db"] as? [String: Any], let entries = db["entries"] as? [[String: Any]] else {
            throw TransferError.wrongFormat
        }
        return try entries.map { entry in
            let info = entry["info"] as? [String: Any] ?? [:]
            let secret = (info["secret"] as? String) ?? ""
            return try make(name: entry["name"] as? String ?? "",
                            issuer: entry["issuer"] as? String ?? "",
                            secret: secret,
                            digits: info["digits"],
                            period: info["period"],
                            algorithm: info["algo"],
                            type: entry["type"],
                            counter: info["counter"])
        }
    }

    private static func twoFAS(_ object: [String: Any]) throws -> [AccountData] {
        guard let services = object["services"] as? [[String: Any]] else { throw TransferError.wrongFormat }
        return try services.compactMap { service in
            guard let otp = service["otp"] as? [String: Any] else { return nil }
            return try make(name: (otp["account"] as? String) ?? (service["name"] as? String) ?? "",
                            issuer: (otp["issuer"] as? String) ?? "",
                            secret: service["secret"] as? String ?? "",
                            digits: otp["digits"],
                            period: otp["period"],
                            algorithm: otp["algorithm"],
                            type: otp["tokenType"],
                            counter: otp["counter"])
        }
    }

    private static func raivo(_ array: [[String: Any]]) throws -> [AccountData] {
        try array.map { item in
            return try make(name: item["account"] as? String ?? "",
                            issuer: item["issuer"] as? String ?? "",
                            secret: item["secret"] as? String ?? "",
                            digits: item["digits"],
                            period: item["timer"] ?? item["period"],
                            algorithm: item["algorithm"],
                            type: item["kind"],
                            counter: item["counter"])
        }
    }

    private static func andOTP(_ array: [[String: Any]]) throws -> [AccountData] {
        try array.map { item in
            return try make(name: item["label"] as? String ?? "",
                            issuer: item["issuer"] as? String ?? "",
                            secret: item["secret"] as? String ?? "",
                            digits: item["digits"],
                            period: item["period"],
                            algorithm: item["algorithm"],
                            type: item["type"],
                            counter: item["counter"])
        }
    }

    private static func bitwarden(_ object: [String: Any]) throws -> [AccountData] {
        guard let items = object["items"] as? [[String: Any]] else { throw TransferError.wrongFormat }
        var accounts: [AccountData] = []
        for item in items {
            guard let login = item["login"] as? [String: Any], let totp = login["totp"] as? String, !totp.isEmpty else { continue }
            if totp.contains("otpauth://") {
                accounts.append(try OTPAuthURL(string: totp).account())
            } else {
                accounts.append(try OTPAuthURL(name: item["name"] as? String ?? "", issuer: "", secret: totp).account())
            }
        }
        guard !accounts.isEmpty else { throw TransferError.nothingToImport }
        return accounts
    }

    private static func genericEntries(_ array: [[String: Any]]) throws -> [AccountData] {
        if let first = array.first, first["otpauth"] != nil || first["uri"] != nil {
            return try array.compactMap { item in
                let raw = (item["otpauth"] as? String) ?? (item["uri"] as? String) ?? ""
                guard raw.contains("otpauth://") else { return nil }
                return try OTPAuthURL(string: raw).account()
            }
        }
        throw TransferError.wrongFormat
    }

    private static func make(name: String, issuer: String, secret: String, digits: Any?, period: Any?,
                             algorithm: Any?, type: Any?, counter: Any?) throws -> AccountData {
        let kind = try text(type, default: "totp").lowercased()
        guard ["totp", "hotp", "steam"].contains(kind),
              let hash = OTPHashAlgorithm(rawValue: try text(algorithm, default: "sha1").lowercased()),
              let secretData = secret.base32DecodedData else { throw TransferError.wrongFormat }
        let steam = kind == "steam" || (kind == "totp" && issuer.lowercased() == "steam")
        let account = AccountData(type: kind == "hotp" ? .HOTP : .TOTP, name: name.isEmpty ? issuer : name,
                                  issuer: issuer, secret: secretData, counter: try integer(counter, default: 0),
                                  digits: try integer(digits, default: 6), period: try integer(period, default: 30),
                                  algorithm: hash, steam: steam)
        try account.validateOTP()
        return account
    }

    private static func text(_ value: Any?, default defaultValue: String) throws -> String {
        guard let value else { return defaultValue }
        guard let string = value as? String else { throw TransferError.wrongFormat }
        return string
    }

    private static func integer<T: FixedWidthInteger>(_ value: Any?, default defaultValue: T) throws -> T {
        guard let value else { return defaultValue }
        if let string = value as? String, let number = T(string) { return number }
        if let raw = value as? NSNumber, CFGetTypeID(raw) != CFBooleanGetTypeID(),
           let number = T(raw.stringValue) { return number }
        throw TransferError.wrongFormat
    }
}

enum IssuerIcon {
    /// Offline symbols. No network and no trademarked artwork.
    static func symbol(for issuer: String) -> String {
        let key = issuer.lowercased()
        if key.contains("google") { return "g.circle" }
        if key.contains("github") { return "chevron.left.forwardslash.chevron.right" }
        if key.contains("apple") { return "apple.logo" }
        if key.contains("steam") { return "gamecontroller" }
        if key.contains("amazon") || key.contains("aws") { return "shippingbox" }
        if key.contains("bank") || key.contains("pay") { return "creditcard" }
        if key.contains("mail") || key.contains("proton") { return "envelope" }
        if key.isEmpty { return "lock.shield" }
        return "key"
    }
}

enum ExtensionBridge {
    static func defaultFolder() -> URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    /// This build has no WidgetKit or AutoFill extension. Remove metadata left by older builds.
    static func cleanObsoleteMetadata(in folder: URL, clearIdentities: Bool) async throws {
        for name in ["widget.json", "autofill.json"] {
            do { try FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
            catch let error as CocoaError where error.code == .fileNoSuchFile { continue }
        }
        if clearIdentities, #available(iOS 18.0, *) {
            try await ASCredentialIdentityStore.shared.removeAllCredentialIdentities()
        }
    }
}
