import XCTest
import SwiftOTP

/// RFC 6238 appendix B vectors (SHA-1, 8 digits).
final class TOTPTests: XCTestCase {
    func testRFC6238Vectors() throws {
        let secret = Data("12345678901234567890".utf8)
        let totp = try XCTUnwrap(TOTP(secret: secret, digits: 8, timeInterval: 30, algorithm: .sha1))
        let vectors: [(TimeInterval, String)] = [
            (59, "94287082"), (1111111109, "07081804"), (1111111111, "14050471"),
            (1234567890, "89005924"), (2000000000, "69279037"),
        ]
        for (time, expected) in vectors {
            XCTAssertEqual(totp.generate(time: Date(timeIntervalSince1970: time)), expected, "t=\(time)")
        }
    }
}
