import XCTest
@testable import open2fa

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

    func testPercentEncodedLabelAndIssuerFromLabelOnly() throws {
        let url = try OTPAuthURL(string: "otpauth://totp/My%20Co:bob%20smith?secret=ABCDEFGH")
        XCTAssertEqual(url.issuer, "My Co")
        XCTAssertEqual(url.name, "bob smith")
    }

    func testCustomParameters() throws {
        let url = try OTPAuthURL(string: "otpauth://totp/x?secret=ABCDEFGH&digits=8&period=60&algorithm=SHA256")
        XCTAssertEqual(url.digits, 8)
        XCTAssertEqual(url.period, 60)
        XCTAssertEqual(url.algorithm, .sha256)
    }

    func testRejects() throws {
        let hotp = try OTPAuthURL(string: "otpauth://hotp/x?secret=ABCD&counter=3")
        XCTAssertEqual(hotp.type, .HOTP)
        XCTAssertEqual(hotp.counter, 3)
        XCTAssertThrowsError(try OTPAuthURL(string: "https://example.com")) { XCTAssertEqual($0 as? OTPAuthURL.ParseError, .notOTPAuth) }
        XCTAssertThrowsError(try OTPAuthURL(string: "otpauth://totp/x")) { XCTAssertEqual($0 as? OTPAuthURL.ParseError, .missingSecret) }
        XCTAssertThrowsError(try OTPAuthURL(string: "otpauth://totp/x?secret=AB&digits=9"))
        XCTAssertThrowsError(try OTPAuthURL(string: "otpauth://totp/x?secret=AB&algorithm=MD5"))
    }

    func testURIRoundTripWithAwkwardIssuer() throws {
        let original = OTPAuthURL(name: "a b", issuer: "Foo & Bar", secret: "ABCDEFGH", digits: 8, period: 45, algorithm: .sha512)
        let parsed = try OTPAuthURL(string: original.uri)
        XCTAssertEqual(parsed, original)
    }
}
