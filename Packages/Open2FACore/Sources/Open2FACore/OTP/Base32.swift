import Foundation

extension String {
    /// RFC 4648 base32, case-insensitive, padding optional.
    public var base32DecodedData: Data? {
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
