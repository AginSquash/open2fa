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

    func testTwoFASAndRaivo() throws {
        let two = """
        {"services":[{"name":"skip"},{"secret":"JBSWY3DPEHPK3PXP","otp":{"account":"me","issuer":"GitHub","digits":8,"period":45,"algorithm":"SHA256","tokenType":"HOTP","counter":3}}]}
        """
        let accounts = try ForeignBackup.accounts(from: Data(two.utf8))
        XCTAssertEqual(accounts.count, 1)
        XCTAssertEqual(accounts[0].type, .HOTP)
        XCTAssertEqual(accounts[0].counter, 3)
        XCTAssertEqual(accounts[0].digits, 8)
        XCTAssertEqual(accounts[0].algorithm, .sha256)

        let raivo = """
        [{"kind":"hotp","account":"me","issuer":"Bank","secret":"JBSWY3DPEHPK3PXP","digits":"8","timer":"45","counter":"2"}]
        """
        let hotp = try ForeignBackup.accounts(from: Data(raivo.utf8))
        XCTAssertEqual(hotp[0].type, .HOTP)
        XCTAssertEqual(hotp[0].digits, 8)
        XCTAssertEqual(hotp[0].period, 45)
        XCTAssertEqual(hotp[0].counter, 2)
    }

    func testBitwardenAndGeneric() throws {
        let json = """
        {"items":[{"name":"bare","login":{"totp":"JBSWY3DPEHPK3PXP"}},{"name":"link","login":{"totp":"otpauth://totp/GitHub:me?secret=JBSWY3DPEHPK3PXP&issuer=GitHub"}},{"name":"skip","login":{}}]}
        """
        let accounts = try ForeignBackup.accounts(from: Data(json.utf8))
        XCTAssertEqual(accounts.count, 2)
        XCTAssertEqual(accounts[0].name, "bare")
        XCTAssertEqual(accounts[1].issuer, "GitHub")
        XCTAssertThrowsError(try ForeignBackup.accounts(from: Data(#"{"items":[{"login":{}}]}"#.utf8))) {
            XCTAssertEqual($0 as? TransferError, .nothingToImport)
        }

        let codes = #"{"codes":[{"otpauth":"otpauth://totp/A:me?secret=JBSWY3DPEHPK3PXP"},{"otpauth":"nope"}]}"#
        XCTAssertEqual(try ForeignBackup.accounts(from: Data(codes.utf8)).count, 1)
        let uris = #"[{"uri":"otpauth://totp/B:me?secret=JBSWY3DPEHPK3PXP"}]"#
        XCTAssertEqual(try ForeignBackup.accounts(from: Data(uris.utf8)).first?.name, "me")
    }

    func testAegisEncryptedAndHOTP() {
        let locked = #"{"header":{"slots":[{}]},"db":{"entries":[]}}"#
        XCTAssertThrowsError(try ForeignBackup.accounts(from: Data(locked.utf8))) { XCTAssertEqual($0 as? TransferError, .wrongFormat) }
        let hotp = #"{"db":{"entries":[{"type":"hotp","name":"me","issuer":"Bank","info":{"secret":"JBSWY3DPEHPK3PXP","counter":4}}]}}"#
        let accounts = try? ForeignBackup.accounts(from: Data(hotp.utf8))
        XCTAssertEqual(accounts?.first?.type, .HOTP)
        XCTAssertEqual(accounts?.first?.counter, 4)
    }

    func testAndOTPCounterAndNames() throws {
        let json = #"[{"secret":"JBSWY3DPEHPK3PXP","issuer":"Steam","label":"","type":"HOTP","algorithm":"SHA256","counter":6}]"#
        let account = try XCTUnwrap(try ForeignBackup.accounts(from: Data(json.utf8)).first)
        XCTAssertEqual(account.type, .HOTP)
        XCTAssertEqual(account.counter, 6)
        XCTAssertFalse(account.steam)
        XCTAssertEqual(account.name, "Steam")
        XCTAssertEqual(account.algorithm, .sha256)
    }

    func testForeignFormatsRejectUnrepresentableParameters() {
        let invalid = [
            #"[{"secret":"MY","label":"A","counter":-1}]"#,
            #"[{"kind":"hotp","secret":"MY","account":"A","counter":"18446744073709551616"}]"#,
            #"[{"secret":"MY","label":"A","digits":true}]"#,
            #"[{"secret":"MY","label":"A","algorithm":"MD5"}]"#,
            #"{"db":{"entries":[{"type":"unknown","name":"A","info":{"secret":"MY"}}]}}"#,
            #"{"services":[{"name":"A","secret":"MY","otp":{"period":301}}]}"#,
            #"{"items":[{"name":"A","login":{"totp":"!!!"}}]}"#
        ]
        for json in invalid {
            XCTAssertThrowsError(try ForeignBackup.accounts(from: Data(json.utf8)), json)
        }
    }

    func testExplicitSteamEntryUsesThirtySecondClock() throws {
        let json = #"{"db":{"entries":[{"type":"steam","name":"A","info":{"secret":"MY======","period":80,"digits":5}}]}}"#
        let account = try XCTUnwrap(try ForeignBackup.accounts(from: Data(json.utf8)).first)
        let now = Date(timeIntervalSince1970: 57)
        let row = AccountCurrentCode(account, currentCode: account.code(at: now), now: now)
        XCTAssertTrue(account.steam)
        XCTAssertEqual(row.period, 30)
        XCTAssertEqual(row.remaining(at: now), 3)
        XCTAssertEqual(row.counter, 1)
        XCTAssertEqual(row.upcomingCode, account.code(at: Date(timeIntervalSince1970: 60)))
    }

    func testRejectsBadSecretsAndUnknownShapes() {
        XCTAssertThrowsError(try ForeignBackup.accounts(from: Data(#"[{"secret":"!!!","issuer":"A","label":"n"}]"#.utf8))) {
            XCTAssertEqual($0 as? TransferError, .wrongFormat)
        }
        XCTAssertThrowsError(try ForeignBackup.accounts(from: Data(#"{"nope":1}"#.utf8))) { XCTAssertEqual($0 as? TransferError, .wrongFormat) }
        XCTAssertThrowsError(try ForeignBackup.accounts(from: Data(#"[{"random":1}]"#.utf8))) { XCTAssertEqual($0 as? TransferError, .wrongFormat) }
        XCTAssertThrowsError(try ForeignBackup.accounts(from: Data("just text".utf8))) { XCTAssertEqual($0 as? TransferError, .wrongFormat) }
    }

    func testOTPAuthListSkipsJunk() throws {
        let text = "\r\n\nnot a code\r\notpauth://totp/GitHub:me?secret=JBSWY3DPEHPK3PXP&issuer=GitHub\n"
        let accounts = try ForeignBackup.accounts(from: Data(text.utf8))
        XCTAssertEqual(accounts.count, 1)
        XCTAssertThrowsError(try ForeignBackup.accounts(from: Data("otpauth://totp/x?secret=AB&digits=9".utf8))) {
            XCTAssertEqual($0 as? TransferError, .nothingToImport)
        }
    }
}
