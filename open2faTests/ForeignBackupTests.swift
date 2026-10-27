import XCTest
@testable import open2fa

final class ForeignBackupTests: XCTestCase {
    func testOTPAuthListAndOTP() throws {
        let text = "otpauth://totp/GitHub:me?secret=JBSWY3DPEHPK3PXP&issuer=GitHub\notpauth://hotp/Bank:me?secret=JBSWY3DPEHPK3PXP&counter=4\n"
        let accounts = try ForeignBackup.accounts(from: Data(text.utf8))
        XCTAssertEqual(accounts.count, 2)
        XCTAssertEqual(accounts[1].type, .HOTP)
        XCTAssertEqual(accounts[1].counter, 4)
    }

    func testAegisAndOTP() throws {
        let json = """
        {"version":1,"db":{"entries":[{"type":"totp","name":"me","issuer":"GitHub","info":{"secret":"JBSWY3DPEHPK3PXP","algo":"SHA1","digits":6,"period":30}}]}}
        """
        let accounts = try ForeignBackup.accounts(from: Data(json.utf8))
        XCTAssertEqual(accounts.first?.issuer, "GitHub")
    }

    func testAndOTP() throws {
        let json = """
        [{"secret":"JBSWY3DPEHPK3PXP","issuer":"Mail","label":"me","digits":8,"type":"TOTP","algorithm":"SHA256","period":30}]
        """
        let accounts = try ForeignBackup.accounts(from: Data(json.utf8))
        XCTAssertEqual(accounts.first?.digits, 8)
        XCTAssertEqual(accounts.first?.algorithm, .sha256)
    }
}
