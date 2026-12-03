import Foundation
import CryptoKit

public enum OTPHashAlgorithm: String, Codable, Sendable, CaseIterable {
    case sha1, sha256, sha512
}

public enum OTP_Type: Codable, Sendable {
    case TOTP
    case HOTP
}

/// TOTP (RFC 6238) and HOTP (RFC 4226) on CryptoKit HMAC.
public enum OTPCode {
    public static func totp(secret: Data, time: Date, period: Int, digits: Int, algorithm: OTPHashAlgorithm) -> String? {
        guard let counter = movingFactor(at: time, period: period) else { return nil }
        return hotp(secret: secret, counter: counter, digits: digits, algorithm: algorithm)
    }

    public static func hotp(secret: Data, counter: UInt64, digits: Int, algorithm: OTPHashAlgorithm) -> String? {
        guard (6...8).contains(digits), !secret.isEmpty else { return nil }
        guard let binary = hotpBinary(secret: secret, counter: counter, algorithm: algorithm) else { return nil }
        let modulo = UInt32(pow(10, Double(digits)))
        let code = binary % modulo
        return String(format: "%0*u", digits, code)
    }

    /// Steam Guard: same HMAC as TOTP, then five characters from Steam's alphabet.
    public static func steam(secret: Data, time: Date) -> String? {
        guard !secret.isEmpty, let counter = movingFactor(at: time, period: 30) else { return nil }
        guard let binary = hotpBinary(secret: secret, counter: counter, algorithm: .sha1) else { return nil }
        let alphabet = Array("23456789BCDFGHJKMNPQRTVWXY")
        var value = binary
        var result = ""
        for _ in 0..<5 {
            result.append(alphabet[Int(value % 26)])
            value /= 26
        }
        return result
    }

    static func movingFactor(at date: Date, period: Int) -> UInt64? {
        let seconds = date.timeIntervalSince1970
        guard period > 0, seconds >= 0,
              let whole = UInt64(exactly: seconds.rounded(.down)) else { return nil }
        return whole / UInt64(period)
    }

    private static func hotpBinary(secret: Data, counter: UInt64, algorithm: OTPHashAlgorithm) -> UInt32? {
        var big = counter.bigEndian
        let message = Data(bytes: &big, count: MemoryLayout<UInt64>.size)
        let mac = hmac(message, secret: secret, algorithm: algorithm)
        guard mac.count >= 4 else { return nil }
        let offset = Int(mac[mac.count - 1] & 0x0f)
        guard offset + 3 < mac.count else { return nil }
        return (UInt32(mac[offset] & 0x7f) << 24)
            | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8)
            | UInt32(mac[offset + 3])
    }

    private static func hmac(_ data: Data, secret: Data, algorithm: OTPHashAlgorithm) -> Data {
        let key = SymmetricKey(data: secret)
        switch algorithm {
        case .sha1:
            return Data(HMAC<Insecure.SHA1>.authenticationCode(for: data, using: key))
        case .sha256:
            return Data(HMAC<SHA256>.authenticationCode(for: data, using: key))
        case .sha512:
            return Data(HMAC<SHA512>.authenticationCode(for: data, using: key))
        }
    }
}
