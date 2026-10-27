import XCTest
@testable import Open2FACore

final class OTPAuthURLTests: XCTestCase {
    func testBasicWithIssuerPrefix() throws {
        let url = try OTPAuthURL(string: "otpauth://totp/GitHub:alice@example.com?secret=jbsw y3dp ehpk3pxp&issuer=GitHub")
        XCTAssertEqual(url.issuer, "GitHub")
        XCTAssertEqual(url.name, "alice@example.com")
        XCTAssertEqual(url.secret, "JBSWY3DPEHPK3PXP")
        XCTAssertEqual(url.digits, 6)
        XCTAssertEqual(url.period, 30)
        XCTAssertEqual(url.algorithm, .sha1)
    }

    func testHOTPCounter() throws {
        let hotp = try OTPAuthURL(string: "otpauth://hotp/x?secret=ABCD&counter=3")
        XCTAssertEqual(hotp.type, .HOTP)
        XCTAssertEqual(hotp.counter, 3)
        let parsed = try OTPAuthURL(string: hotp.uri)
        XCTAssertEqual(parsed, hotp)
    }

    func testRejects() {
        XCTAssertThrowsError(try OTPAuthURL(string: "https://example.com")) { XCTAssertEqual($0 as? OTPAuthURL.ParseError, .notOTPAuth) }
        XCTAssertThrowsError(try OTPAuthURL(string: "otpauth://totp/x")) { XCTAssertEqual($0 as? OTPAuthURL.ParseError, .missingSecret) }
        XCTAssertThrowsError(try OTPAuthURL(string: "otpauth://totp/x?secret=AB&digits=9"))
        XCTAssertThrowsError(try OTPAuthURL(string: "otpauth://totp/x?secret=AB&algorithm=MD5"))
    }
}
