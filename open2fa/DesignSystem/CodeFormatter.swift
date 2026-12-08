import Foundation

/// Pure formatting and accessibility helpers for OTP codes (TOTP, HOTP, and Steam Guard).
enum CodeFormatter: Sendable {
    /// Formats a code for display:
    /// - Steam Guard (5 alphanumeric chars): returned unbroken (`"R4M7K"`).
    /// - 6 digits: `"123 456"`.
    /// - 7 digits: `"123 4567"`.
    /// - 8 digits: `"1234 5678"`.
    /// - Hidden: `"••• •••"` (or `"•••••"` for Steam, `"•••• ••••"` for 8 digits).
    /// - Nil / empty: `unavailableText`.
    static func display(
        _ rawCode: String?,
        isSteam: Bool = false,
        hidden: Bool = false,
        unavailableText: String = String(localized: "Code unavailable")
    ) -> String {
        guard let code = rawCode, !code.isEmpty else {
            return unavailableText
        }
        if hidden {
            return masked(length: code.count, isSteam: isSteam)
        }
        return grouped(code, isSteam: isSteam)
    }

    /// Formats a Base32 secret into 4-character groups for manual transfer display.
    static func groupedSecret(_ rawSecret: String) -> String {
        let cleaned = rawSecret.filter { !$0.isWhitespace }.uppercased()
        guard !cleaned.isEmpty else { return "" }
        var groups: [String] = []
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            let next = cleaned.index(index, offsetBy: 4, limitedBy: cleaned.endIndex) ?? cleaned.endIndex
            groups.append(String(cleaned[index..<next]))
            index = next
        }
        return groups.joined(separator: " ")
    }

    /// Formats the code for VoiceOver (`"9 4 9 4 2 3"` or `"Hidden"`).
    static func accessibilityValue(
        _ rawCode: String?,
        hidden: Bool = false,
        hiddenText: String = String(localized: "Hidden")
    ) -> String {
        guard let code = rawCode, !code.isEmpty, !hidden else {
            return hiddenText
        }
        return code.map(String.init).joined(separator: " ")
    }

    /// Formats an upcoming code preview (`"→ 482 103"`), or `nil` when unavailable or hidden.
    static func upcomingDisplay(_ upcomingCode: String?, isSteam: Bool = false, hidden: Bool = false) -> String? {
        guard !hidden, let upcomingCode, !upcomingCode.isEmpty else { return nil }
        return "→ \(grouped(upcomingCode, isSteam: isSteam))"
    }

    private static func grouped(_ code: String, isSteam: Bool) -> String {
        if isSteam || code.count <= 5 {
            return code
        }
        let mid = code.index(code.startIndex, offsetBy: code.count / 2)
        return "\(code[..<mid]) \(code[mid...])"
    }

    private static func masked(length: Int, isSteam: Bool) -> String {
        let count = max(length, 1)
        if isSteam || count <= 5 {
            return String(repeating: "•", count: count)
        }
        let left = count / 2
        let right = count - left
        return "\(String(repeating: "•", count: left)) \(String(repeating: "•", count: right))"
    }
}
