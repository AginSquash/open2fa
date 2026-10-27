import XCTest
@testable import Open2FACore

final class OTPTests: XCTestCase {
    func testRFC6238Vectors() {
        let secret = Data("12345678901234567890".utf8)
        let vectors: [(TimeInterval, String)] = [
            (59, "94287082"), (1111111109, "07081804"), (1111111111, "14050471"),
            (1234567890, "89005924"), (2000000000, "69279037"),
        ]
        for (time, expected) in vectors {
            XCTAssertEqual(OTPCode.totp(secret: secret, time: Date(timeIntervalSince1970: time), period: 30, digits: 8, algorithm: .sha1), expected)
        }
    }

    func testRFC4226Vectors() {
        let secret = Data("12345678901234567890".utf8)
        let expected = ["755224", "287082", "359152", "969429", "338314", "254676", "287922", "162583", "399871", "520489"]
        for (counter, code) in expected.enumerated() {
            XCTAssertEqual(OTPCode.hotp(secret: secret, counter: UInt64(counter), digits: 6, algorithm: .sha1), code)
        }
    }

    func testRFC6238SHA256AndSHA512() {
        let sha256 = Data("12345678901234567890123456789012".utf8)
        XCTAssertEqual(OTPCode.totp(secret: sha256, time: Date(timeIntervalSince1970: 59), period: 30, digits: 8, algorithm: .sha256), "46119246")
        let sha512 = Data("1234567890123456789012345678901234567890123456789012345678901234".utf8)
        XCTAssertEqual(OTPCode.totp(secret: sha512, time: Date(timeIntervalSince1970: 59), period: 30, digits: 8, algorithm: .sha512), "90693936")
    }
}
