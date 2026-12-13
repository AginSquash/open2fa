import XCTest
@testable import Open2FACore

final class OTPAuthURLTests: XCTestCase {
    func testExportNeverRelabelsColonSeparatedNames() throws {
        let ambiguous = OTPAuthURL(name: "team:alice", issuer: "", secret: "MY")
        XCTAssertThrowsError(try ambiguous.uri) {
            XCTAssertEqual($0 as? OTPAuthURL.ParseError, .ambiguousLabel)
        }
        for name in ["alice", "team:alice"] {
            let item = OTPAuthURL(name: name, issuer: "prod:GitHub", secret: "MY")
            XCTAssertEqual(try OTPAuthURL(string: item.uri), item)
        }
    }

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

    func testLabelWithoutIssuer() throws {
        let url = try OTPAuthURL(string: "otpauth://totp/alice?secret=JBSWY3DPEHPK3PXP")
        XCTAssertEqual(url.issuer, "")
        XCTAssertEqual(url.name, "alice")
    }

    func testQueryIssuerOverridesLabel() throws {
        let url = try OTPAuthURL(string: "otpauth://totp/GitHub:alice?secret=JBSWY3DPEHPK3PXP&issuer=Other")
        XCTAssertEqual(url.issuer, "Other")
        XCTAssertEqual(url.name, "alice")
    }

    func testEmptyAccountUsesIssuerAsName() throws {
        let url = try OTPAuthURL(string: "otpauth://totp/GitHub:?secret=JBSWY3DPEHPK3PXP")
        XCTAssertEqual(url.name, "GitHub")
    }

    func testSchemeAndTypeAreCaseInsensitive() throws {
        let url = try OTPAuthURL(string: "OTPAUTH://TOTP/alice?secret=JBSWY3DPEHPK3PXP")
        XCTAssertEqual(url.type, .TOTP)
        XCTAssertEqual(url.name, "alice")
    }

    func testPercentDecoding() throws {
        let url = try OTPAuthURL(string: "otpauth://totp/Example%20Co:alice%40example.com?secret=JBSWY3DPEHPK3PXP")
        XCTAssertEqual(url.issuer, "Example Co")
        XCTAssertEqual(url.name, "alice@example.com")
    }

    func testParameterBounds() throws {
        XCTAssertNotNil(try? OTPAuthURL(string: "otpauth://totp/a?secret=AB&digits=6"))
        XCTAssertNotNil(try? OTPAuthURL(string: "otpauth://totp/a?secret=AB&digits=7"))
        XCTAssertNotNil(try? OTPAuthURL(string: "otpauth://totp/a?secret=AB&digits=8"))
        assertInvalid("otpauth://totp/a?secret=AB&digits=5", "digits")
        assertInvalid("otpauth://totp/a?secret=AB&digits=9", "digits")
        assertInvalid("otpauth://totp/a?secret=AB&digits=abc", "digits")
        XCTAssertNotNil(try? OTPAuthURL(string: "otpauth://totp/a?secret=AB&period=1"))
        XCTAssertNotNil(try? OTPAuthURL(string: "otpauth://totp/a?secret=AB&period=300"))
        assertInvalid("otpauth://totp/a?secret=AB&period=0", "period")
        assertInvalid("otpauth://totp/a?secret=AB&period=301", "period")
        XCTAssertEqual(try OTPAuthURL(string: "otpauth://totp/a?secret=AB&algorithm=sha256").algorithm, .sha256)
        XCTAssertEqual(try OTPAuthURL(string: "otpauth://totp/a?secret=AB&algorithm=SHA512").algorithm, .sha512)
    }

    func testHOTPCounterRules() {
        assertInvalid("otpauth://hotp/a?secret=AB&counter=abc", "counter")
        let totp = try? OTPAuthURL(string: "otpauth://totp/a?secret=AB&counter=abc")
        XCTAssertEqual(totp?.counter, 0)
        XCTAssertEqual(totp?.type, .TOTP)
    }

    func testSteamIssuer() throws {
        let url = try OTPAuthURL(string: "otpauth://totp/Steam:alice?secret=AB&issuer=Steam")
        XCTAssertTrue(url.steam)
    }

    func testRejectsMalformedSecretsDuplicateParametersAndLossyExport() throws {
        for query in ["secret=ABCDE=", "secret=%C3%9F", "secret=MY&Secret=MZXQ"] {
            XCTAssertThrowsError(try OTPAuthURL(string: "otpauth://totp/n?" + query))
        }
        assertInvalid("otpauth://hotp/n?secret=MY&counter=18446744073709551616", "counter")
        assertInvalid("otpauth://hotp/n?secret=MY&counter=-1", "counter")
        let steam = OTPAuthURL(name: "n", issuer: "Game", secret: "MY", steam: true)
        XCTAssertThrowsError(try steam.uri) { XCTAssertEqual($0 as? OTPAuthURL.ParseError, .unsupportedSteamExport) }
        let standard = OTPAuthURL(name: "n", issuer: "Steam", secret: "MY", type: .HOTP)
        XCTAssertEqual(try OTPAuthURL(string: standard.uri), standard)
    }

    func testMissingAndUnknown() {
        XCTAssertThrowsError(try OTPAuthURL(string: "otpauth://unknown/a?secret=AB")) { XCTAssertEqual($0 as? OTPAuthURL.ParseError, .notOTPAuth) }
        XCTAssertThrowsError(try OTPAuthURL(string: "otpauth://totp/a?secret=")) { XCTAssertEqual($0 as? OTPAuthURL.ParseError, .missingSecret) }
        XCTAssertThrowsError(try OTPAuthURL(string: "otpauth://totp/a?secret=%20%20")) { XCTAssertEqual($0 as? OTPAuthURL.ParseError, .missingSecret) }
    }

    func testURIOmitsDefaultsAndRoundTrips() throws {
        let url = try OTPAuthURL(string: "otpauth://totp/Ex:alice?secret=JBSWY3DPEHPK3PXP&digits=8&period=45&algorithm=SHA256&issuer=Ex")
        XCTAssertFalse(try url.uri.contains("counter"))
        let plain = OTPAuthURL(name: "alice", issuer: "", secret: "ABCD")
        XCTAssertFalse(try plain.uri.contains("digits="))
        XCTAssertFalse(try plain.uri.contains("period="))
        XCTAssertFalse(try plain.uri.contains("algorithm="))
        XCTAssertEqual(try OTPAuthURL(string: url.uri), url)
    }

    func testErrorDescriptions() {
        for error in [OTPAuthURL.ParseError.notOTPAuth, .missingSecret, .invalidParameter("digits")] {
            XCTAssertNotNil(error.errorDescription)
        }
    }

    func testRejects() {
        XCTAssertThrowsError(try OTPAuthURL(string: "https://example.com")) { XCTAssertEqual($0 as? OTPAuthURL.ParseError, .notOTPAuth) }
        XCTAssertThrowsError(try OTPAuthURL(string: "otpauth://totp/x")) { XCTAssertEqual($0 as? OTPAuthURL.ParseError, .missingSecret) }
        XCTAssertThrowsError(try OTPAuthURL(string: "otpauth://totp/x?secret=AB&digits=9"))
        XCTAssertThrowsError(try OTPAuthURL(string: "otpauth://totp/x?secret=AB&algorithm=MD5"))
    }

    private func assertInvalid(_ string: String, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try OTPAuthURL(string: string), file: file, line: line) {
            XCTAssertEqual($0 as? OTPAuthURL.ParseError, .invalidParameter(name), file: file, line: line)
        }
    }
}
