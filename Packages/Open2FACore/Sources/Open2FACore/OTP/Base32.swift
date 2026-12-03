import Foundation

extension String {
    /// RFC 4648 base32, case-insensitive, padding optional.
    public var base32DecodedData: Data? {
        var buffer = 0
        var bits = 0
        var symbols = 0
        var padding = 0
        var output = Data()
        for character in self where !character.isWhitespace {
            if character == "=" {
                padding += 1
                continue
            }
            guard padding == 0, let ascii = character.asciiValue else { return nil }
            let value: UInt8
            switch ascii {
            case 65...90: value = ascii - 65
            case 97...122: value = ascii - 97
            case 50...55: value = ascii - 50 + 26
            default: return nil
            }
            symbols += 1
            buffer = (buffer << 5) | Int(value)
            bits += 5
            if bits >= 8 {
                bits -= 8
                output.append(UInt8(buffer >> bits))
                buffer &= (1 << bits) - 1
            }
        }
        let remainder = symbols % 8
        guard [0, 2, 4, 5, 7].contains(remainder),
              padding == 0 || (remainder != 0 && padding == 8 - remainder) else { return nil }
        return output.isEmpty ? nil : output
    }
}

extension Data {
    public var base32EncodedString: String {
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
