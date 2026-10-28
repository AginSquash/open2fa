import Foundation
import AuthenticationServices

/// Importers for other authenticators. Encrypted exports are rejected; the user exports them in the clear first.
enum ForeignBackup {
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
            accounts.append(account(from: url))
        }
        guard !accounts.isEmpty else { throw TransferError.nothingToImport }
        return accounts
    }

    private static func account(from url: OTPAuthURL) -> AccountData {
        let secret = url.secret.base32DecodedData ?? Data()
        return AccountData(type: url.type, name: url.name, issuer: url.issuer, secret: secret,
                           counter: url.counter, digits: url.digits, period: url.period, algorithm: url.algorithm, steam: url.steam)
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
            let type = ((entry["type"] as? String) ?? "totp").lowercased() == "hotp" ? OTP_Type.HOTP : OTP_Type.TOTP
            return try make(name: entry["name"] as? String ?? "",
                            issuer: entry["issuer"] as? String ?? "",
                            secret: secret,
                            digits: info["digits"] as? Int ?? 6,
                            period: info["period"] as? Int ?? 30,
                            algorithm: info["algo"] as? String,
                            type: type,
                            counter: info["counter"] as? UInt ?? 0)
        }
    }

    private static func twoFAS(_ object: [String: Any]) throws -> [AccountData] {
        guard let services = object["services"] as? [[String: Any]] else { throw TransferError.wrongFormat }
        return try services.compactMap { service in
            guard let otp = service["otp"] as? [String: Any] else { return nil }
            let token = ((otp["tokenType"] as? String) ?? "TOTP").uppercased()
            return try make(name: (otp["account"] as? String) ?? (service["name"] as? String) ?? "",
                            issuer: (otp["issuer"] as? String) ?? "",
                            secret: service["secret"] as? String ?? "",
                            digits: otp["digits"] as? Int ?? 6,
                            period: otp["period"] as? Int ?? 30,
                            algorithm: otp["algorithm"] as? String,
                            type: token == "HOTP" ? .HOTP : .TOTP,
                            counter: otp["counter"] as? UInt ?? 0)
        }
    }

    private static func raivo(_ array: [[String: Any]]) throws -> [AccountData] {
        try array.map { item in
            let kind = ((item["kind"] as? String) ?? "totp").lowercased()
            return try make(name: item["account"] as? String ?? "",
                            issuer: item["issuer"] as? String ?? "",
                            secret: item["secret"] as? String ?? "",
                            digits: int(item["digits"]) ?? 6,
                            period: int(item["timer"]) ?? int(item["period"]) ?? 30,
                            algorithm: item["algorithm"] as? String,
                            type: kind == "hotp" ? .HOTP : .TOTP,
                            counter: UInt(int(item["counter"]) ?? 0))
        }
    }

    private static func andOTP(_ array: [[String: Any]]) throws -> [AccountData] {
        try array.map { item in
            let type = ((item["type"] as? String) ?? "TOTP").uppercased() == "HOTP" ? OTP_Type.HOTP : OTP_Type.TOTP
            return try make(name: item["label"] as? String ?? "",
                            issuer: item["issuer"] as? String ?? "",
                            secret: item["secret"] as? String ?? "",
                            digits: item["digits"] as? Int ?? 6,
                            period: item["period"] as? Int ?? 30,
                            algorithm: item["algorithm"] as? String,
                            type: type,
                            counter: UInt(item["counter"] as? Int ?? 0))
        }
    }

    private static func bitwarden(_ object: [String: Any]) throws -> [AccountData] {
        guard let items = object["items"] as? [[String: Any]] else { throw TransferError.wrongFormat }
        var accounts: [AccountData] = []
        for item in items {
            guard let login = item["login"] as? [String: Any], let totp = login["totp"] as? String, !totp.isEmpty else { continue }
            if totp.contains("otpauth://") {
                accounts.append(account(from: try OTPAuthURL(string: totp)))
            } else if let data = totp.base32DecodedData {
                accounts.append(AccountData(name: item["name"] as? String ?? "", issuer: "", secret: data))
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
                return account(from: try OTPAuthURL(string: raw))
            }
        }
        throw TransferError.wrongFormat
    }

    private static func make(name: String, issuer: String, secret: String, digits: Int, period: Int,
                             algorithm: String?, type: OTP_Type, counter: UInt) throws -> AccountData {
        guard let data = secret.filter({ !$0.isWhitespace }).base32DecodedData else { throw TransferError.wrongFormat }
        let hash = OTPHashAlgorithm(rawValue: (algorithm ?? "sha1").lowercased()) ?? .sha1
        let steam = issuer.lowercased() == "steam"
        return AccountData(type: type, name: name.isEmpty ? issuer : name, issuer: issuer, secret: data,
                           counter: counter, digits: digits, period: period, algorithm: hash, steam: steam)
    }

    private static func int(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? String { return Int(value) }
        return nil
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
    struct WidgetItem: Codable {
        var issuer: String
        var name: String
        var favorite: Bool
    }

    struct AutofillRecord: Codable {
        var id: String
        var issuer: String
        var name: String
        var iv: Data
        var accountData: Data
        var cipherVersion: Int
    }

    static func defaultFolder() -> URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static func writeWidget(codes: [AccountData], enabled: Bool, folder: URL = ExtensionBridge.defaultFolder()) {
        let url = file("widget.json", folder: folder)
        guard enabled else { try? FileManager.default.removeItem(at: url); return }
        let items = codes.map { WidgetItem(issuer: $0.issuer, name: $0.name, favorite: $0.isFavorite) }
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: url, options: .atomic)
        protect(url)
    }

    /// Ciphertext plus the issuer and name, written only when the user turns AutoFill on.
    static func writeAutofill(records: [AccountRecord], labels: [String: (issuer: String, name: String)], enabled: Bool, folder: URL = ExtensionBridge.defaultFolder(), updatesCredentialStore: Bool = true) {
        let url = file("autofill.json", folder: folder)
        guard enabled else {
            try? FileManager.default.removeItem(at: url)
            if updatesCredentialStore, #available(iOS 18.0, *) {
                Task { try? await ASCredentialIdentityStore.shared.removeAllCredentialIdentities() }
            }
            return
        }
        let payload = records.filter(\.isLive).map { record in
            let label = labels[record.id]
            return AutofillRecord(id: record.id, issuer: label?.issuer ?? "", name: label?.name ?? "",
                                  iv: record.iv, accountData: record.accountData, cipherVersion: record.cipherVersion)
        }
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: url, options: .atomic)
        protect(url)
        if updatesCredentialStore, #available(iOS 18.0, *) {
            let identities: [ASCredentialIdentity] = payload.map { item in
                let service = item.issuer.isEmpty ? item.name : item.issuer
                return ASOneTimeCodeCredentialIdentity(
                    serviceIdentifier: ASCredentialServiceIdentifier(identifier: service, type: .domain),
                    label: item.name.isEmpty ? service : item.name,
                    recordIdentifier: item.id
                )
            }
            Task { try? await ASCredentialIdentityStore.shared.replaceCredentialIdentities(identities) }
        }
    }

    static func readWidget(folder: URL = ExtensionBridge.defaultFolder()) -> [WidgetItem] {
        guard let data = try? Data(contentsOf: file("widget.json", folder: folder)),
              let items = try? JSONDecoder().decode([WidgetItem].self, from: data) else { return [] }
        return items
    }

    private static func file(_ name: String, folder: URL) -> URL {
        folder.appendingPathComponent(name)
    }

    private static func protect(_ url: URL) {
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }
}
