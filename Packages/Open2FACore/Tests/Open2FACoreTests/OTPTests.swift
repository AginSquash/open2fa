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

    func testRejectsBadParameters() {
        let secret = Data("12345678901234567890".utf8)
        let time = Date(timeIntervalSince1970: 59)
        XCTAssertNil(OTPCode.totp(secret: secret, time: time, period: 30, digits: 5, algorithm: .sha1))
        XCTAssertNil(OTPCode.totp(secret: secret, time: time, period: 30, digits: 9, algorithm: .sha1))
        XCTAssertNil(OTPCode.totp(secret: secret, time: time, period: 0, digits: 6, algorithm: .sha1))
        XCTAssertNil(OTPCode.totp(secret: Data(), time: time, period: 30, digits: 6, algorithm: .sha1))
        XCTAssertNil(OTPCode.hotp(secret: secret, counter: 0, digits: 5, algorithm: .sha1))
        XCTAssertNil(OTPCode.hotp(secret: secret, counter: 0, digits: 9, algorithm: .sha1))
        XCTAssertNil(OTPCode.hotp(secret: Data(), counter: 0, digits: 6, algorithm: .sha1))
    }

    func testSevenDigitsKeepWidth() {
        let secret = Data("12345678901234567890".utf8)
        let code = OTPCode.totp(secret: secret, time: Date(timeIntervalSince1970: 1111111109), period: 30, digits: 7, algorithm: .sha1)
        XCTAssertEqual(code, "7081804")
        XCTAssertEqual(code?.count, 7)
    }

    func testHOTPLongerHashesAreStable() {
        let secret = Data("12345678901234567890".utf8)
        for algorithm in [OTPHashAlgorithm.sha256, .sha512] {
            let first = OTPCode.hotp(secret: secret, counter: 1, digits: 8, algorithm: algorithm)
            let second = OTPCode.hotp(secret: secret, counter: 1, digits: 8, algorithm: algorithm)
            XCTAssertEqual(first?.count, 8)
            XCTAssertEqual(first, second)
        }
    }

    func testSteamAlphabetAndWindow() {
        let secret = Data("12345678901234567890".utf8)
        let alphabet = Set("23456789BCDFGHJKMNPQRTVWXY")
        // golden, recorded from implementation
        let code = OTPCode.steam(secret: secret, time: Date(timeIntervalSince1970: 59))
        XCTAssertEqual(code, "PV9M4")
        XCTAssertEqual(code?.count, 5)
        XCTAssertTrue(code?.allSatisfy { alphabet.contains($0) } == true)
        XCTAssertEqual(OTPCode.steam(secret: secret, time: Date(timeIntervalSince1970: 60)),
                       OTPCode.steam(secret: secret, time: Date(timeIntervalSince1970: 89)))
        XCTAssertNil(OTPCode.steam(secret: Data(), time: Date(timeIntervalSince1970: 59)))
    }
}
