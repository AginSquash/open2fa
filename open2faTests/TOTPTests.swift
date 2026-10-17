import XCTest
import SwiftOTP
@testable import open2fa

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

    /// AccountData must honour digits / period / algorithm (RFC 6238 SHA-256 and SHA-512 seeds).
    func testAccountDataParameters() throws {
        let sha256 = AccountData(name: "a", issuer: "", secret: Data("12345678901234567890123456789012".utf8), digits: 8, algorithm: .sha256)
        XCTAssertEqual(sha256.code(at: Date(timeIntervalSince1970: 59)), "46119246")

        let sha512 = AccountData(name: "a", issuer: "", secret: Data("1234567890123456789012345678901234567890123456789012345678901234".utf8), digits: 8, algorithm: .sha512)
        XCTAssertEqual(sha512.code(at: Date(timeIntervalSince1970: 59)), "90693936")

        let sixty = AccountData(name: "a", issuer: "", secret: Data("12345678901234567890".utf8), period: 60)
        XCTAssertEqual(sixty.code(at: Date(timeIntervalSince1970: 61)), sixty.code(at: Date(timeIntervalSince1970: 119)))
        XCTAssertNotEqual(sixty.code(at: Date(timeIntervalSince1970: 59)), sixty.code(at: Date(timeIntervalSince1970: 61)))
    }

    /// Records written before digits/period/algorithm existed decode with the old behaviour.
    func testOldRecordDecodesWithDefaults() throws {
        let old = #"{"id":"x","type":{"TOTP":{}},"name":"n","issuer":"i","secret":"AQID","counter":0,"creation_date":0,"modified_date":0}"#
        let account = try JSONDecoder().decode(AccountData.self, from: Data(old.utf8))
        XCTAssertEqual(account.digits, 6)
        XCTAssertEqual(account.period, 30)
        XCTAssertEqual(account.algorithm, .sha1)
    }
}
