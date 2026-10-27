import Foundation
import CryptoKit

extension String {
    /// RFC 4648 base32, case-insensitive, padding optional.
    var base32DecodedData: Data? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var values = [UInt8: UInt8]()
        for (index, character) in alphabet.enumerated() {
            values[UInt8(character.asciiValue ?? 0)] = UInt8(index)
        }
        let cleaned = uppercased().filter { $0 != "=" && !$0.isWhitespace }
        var buffer = 0
        var bits = 0
        var output = Data()
        for byte in cleaned.utf8 {
            guard let value = values[byte] else { return nil }
            buffer = (buffer << 5) | Int(value)
            bits += 5
            if bits >= 8 {
                bits -= 8
                output.append(UInt8((buffer >> bits) & 0xff))
            }
        }
        return output.isEmpty ? nil : output
    }
}

extension Data {
    var base32EncodedString: String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var result = ""
        var buffer = 0
        var bits = 0
        for byte in self {
            buffer = (buffer << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                result.append(alphabet[(buffer >> bits) & 0x1f])
            }
        }
        if bits > 0 {
            result.append(alphabet[(buffer << (5 - bits)) & 0x1f])
        }
        return result
    }
}

/// TOTP (RFC 6238) and HOTP (RFC 4226) on CryptoKit HMAC.
enum OTPCode {
    static func totp(secret: Data, time: Date, period: Int, digits: Int, algorithm: OTPHashAlgorithm) -> String? {
        guard period > 0, (6...8).contains(digits) else { return nil }
        let counter = UInt64(time.timeIntervalSince1970) / UInt64(period)
        return hotp(secret: secret, counter: counter, digits: digits, algorithm: algorithm)
    }

    static func hotp(secret: Data, counter: UInt64, digits: Int, algorithm: OTPHashAlgorithm) -> String? {
        guard (6...8).contains(digits), !secret.isEmpty else { return nil }
        guard let binary = hotpBinary(secret: secret, counter: counter, algorithm: algorithm) else { return nil }
        let modulo = UInt32(pow(10, Double(digits)))
        let code = binary % modulo
        return String(format: "%0*u", digits, code)
    }

    /// Steam Guard: same HMAC as TOTP, then five characters from Steam's alphabet.
    static func steam(secret: Data, time: Date) -> String? {
        guard !secret.isEmpty else { return nil }
        let counter = UInt64(time.timeIntervalSince1970) / 30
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
