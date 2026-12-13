import Foundation
import AuthenticationServices
import UniformTypeIdentifiers
import CoreFoundation

/// Importers for other authenticators. Encrypted exports are rejected; the user exports them in the clear first.
enum ForeignBackup {
    static let fileTypes: [UTType] = [.json, .plainText] + [UTType(filenameExtension: "2fas", conformingTo: .data)].compactMap { $0 }

    struct Issue: Identifiable, Equatable {
        enum Reason { case missingOTP, invalidOTP, invalidLink, missingSecret }
        let id: Int
        let reason: Reason

        var message: String {
            let text: String
            switch reason {
            case .missingOTP: text = String(localized: "Missing OTP settings")
            case .invalidOTP: text = String(localized: "Invalid OTP settings")
            case .invalidLink: text = String(localized: "Invalid OTP link")
            case .missingSecret: text = String(localized: "Missing or invalid secret")
            }
            return String(format: String(localized: "Row %d — %@"), id, text)
        }
    }

    struct Decoded {
        var accounts: [AccountData] = []
        var issues: [Issue] = []

        mutating func reject(_ row: Int, _ reason: Issue.Reason) {
            issues.append(Issue(id: row, reason: reason))
        }
    }

    static func decode(_ data: Data) throws -> Decoded {
        if let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.hasPrefix("{"), !trimmed.hasPrefix("["), trimmed.localizedCaseInsensitiveContains("otpauth://") {
                var result = Decoded()
                for (offset, raw) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
                    let line = raw.trimmingCharacters(in: .whitespaces)
                    guard !line.isEmpty else { continue }
                    do { result.accounts.append(try OTPAuthURL(string: line).account()) }
                    catch { result.reject(offset + 1, .invalidLink) }
                }
                return result
            }
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) else { throw TransferError.wrongFormat }
        if let object = json as? [String: Any] {
            if object["db"] != nil { return Decoded(accounts: try aegis(object)) }
            if object["services"] != nil { return try twoFAS(object) }
            if object["items"] != nil { return try bitwarden(object) }
            if let codes = object["codes"] as? [Any] { return try genericEntries(codes) }
        }
        if let array = json as? [Any] {
            if let rows = array as? [[String: Any]] {
                if rows.first?["kind"] != nil { return Decoded(accounts: try raivo(rows)) }
                if rows.first?["secret"] != nil { return Decoded(accounts: try andOTP(rows)) }
            }
            return try genericEntries(array)
        }
        throw TransferError.wrongFormat
    }

    static func accounts(from data: Data) throws -> [AccountData] {
        let decoded = try decode(data)
        guard !decoded.accounts.isEmpty else { throw TransferError.nothingToImport }
        return decoded.accounts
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

    private static func twoFAS(_ object: [String: Any]) throws -> Decoded {
        guard let services = object["services"] as? [Any] else { throw TransferError.wrongFormat }
        var result = Decoded()
        for (index, row) in services.enumerated() {
            guard let service = row as? [String: Any], let otp = service["otp"] as? [String: Any] else {
                result.reject(index + 1, .missingOTP)
                continue
            }
            guard let secret = service["secret"] as? String, secret.base32DecodedData?.isEmpty == false else {
                result.reject(index + 1, .missingSecret)
                continue
            }
            do {
                let account = try make(name: (otp["account"] as? String) ?? (service["name"] as? String) ?? "",
                                       issuer: (otp["issuer"] as? String) ?? "", secret: secret,
                                       digits: otp["digits"], period: otp["period"], algorithm: otp["algorithm"],
                                       type: otp["tokenType"], counter: otp["counter"])
                result.accounts.append(account)
            } catch { result.reject(index + 1, .invalidOTP) }
        }
        return result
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

    private static func bitwarden(_ object: [String: Any]) throws -> Decoded {
        guard let items = object["items"] as? [Any] else { throw TransferError.wrongFormat }
        var result = Decoded()
        for (index, row) in items.enumerated() {
            guard let item = row as? [String: Any], let login = item["login"] as? [String: Any],
                  let totp = login["totp"] as? String, !totp.isEmpty else {
                result.reject(index + 1, .missingOTP)
                continue
            }
            do {
                let url = try totp.localizedCaseInsensitiveContains("otpauth://")
                    ? OTPAuthURL(string: totp)
                    : OTPAuthURL(name: item["name"] as? String ?? "", issuer: "", secret: totp)
                result.accounts.append(try url.account())
            } catch { result.reject(index + 1, .invalidOTP) }
        }
        return result
    }

    private static func genericEntries(_ array: [Any]) throws -> Decoded {
        var recognized = false
        var result = Decoded()
        for (index, row) in array.enumerated() {
            let item = row as? [String: Any]
            guard let raw = (item?["otpauth"] as? String) ?? (item?["uri"] as? String) else {
                result.reject(index + 1, .invalidLink)
                continue
            }
            recognized = true
            do { result.accounts.append(try OTPAuthURL(string: raw).account()) }
            catch { result.reject(index + 1, .invalidLink) }
        }
        guard recognized else { throw TransferError.wrongFormat }
        return result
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
