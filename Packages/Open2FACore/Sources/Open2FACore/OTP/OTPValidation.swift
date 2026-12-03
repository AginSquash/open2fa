import Foundation

public extension AccountData {
    func validateOTP() throws {
        guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw OTPAuthURL.ParseError.invalidParameter("id") }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw OTPAuthURL.ParseError.invalidParameter("name") }
        guard !secret.isEmpty else { throw OTPAuthURL.ParseError.missingSecret }
        guard (6...8).contains(digits) || (steam && digits == 5) else { throw OTPAuthURL.ParseError.invalidParameter("digits") }
        guard (1...300).contains(period) else { throw OTPAuthURL.ParseError.invalidParameter("period") }
        guard !steam || type == .TOTP else { throw OTPAuthURL.ParseError.invalidParameter("type") }
        guard OTPCode.movingFactor(at: creation_date, period: 1) != nil,
              OTPCode.movingFactor(at: modified_date, period: 1) != nil else { throw OTPAuthURL.ParseError.invalidParameter("date") }
    }
}
