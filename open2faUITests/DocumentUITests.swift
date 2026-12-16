#if targetEnvironment(simulator)
import XCTest

/// The files travel through UIDocumentPicker in both directions. Each example
/// retains an existing account and checks the actual parameters after a merge.
@MainActor
final class DocumentUITests: VaultUITestCase {
    func testAegisSteamAccountKeepsItsFiveCharacterCode() {
        let fixture = PickerFixture("""
        {"db":{"entries":[{"type":"steam","issuer":"Games","name":"alex",
        "info":{"secret":"JBSWY3DPEHPK3PXP","digits":5,"period":30}}]}}
        """)
        let app = merge(fixture, issuer: "Games", parameters: "Steam Guard · 30 s")
        let value = id(A11y.detailCode, in: app).value as? String
        XCTAssertEqual(value?.filter { !$0.isWhitespace }.count, 5)
    }

    func testRaivoCounterIsNotAdvancedByImport() {
        let fixture = PickerFixture("""
        [{"kind":"hotp","issuer":"Raivo","account":"alex","digits":"6",
        "secret":"GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ","counter":"1"}]
        """)
        let app = merge(fixture, issuer: "Raivo", parameters: "HOTP · #1")
        let value = id(A11y.detailCode, in: app)
        XCTAssertEqual(value.value as? String, "2 8 7 0 8 2")
        tap(app.buttons[A11y.detailNextHOTP])
        XCTAssertEqual(value.value as? String, "3 5 9 1 5 2")
    }

    func testAndOTPAlgorithmDigitsAndPeriodSurviveImport() {
        let fixture = PickerFixture("""
        [{"secret":"JBSWY3DPEHPK3PXP","issuer":"andOTP","label":"alex",
        "digits":8,"type":"TOTP","algorithm":"SHA256","period":45}]
        """)
        merge(fixture, issuer: "andOTP", parameters: "TOTP · SHA256 · 8 digits · 45 s")
    }

    func testBitwardenSkipsLoginsWithoutOtpAndListsTheRow() {
        let fixture = PickerFixture("""
        {"items":[
            {"name":"personal","login":{"totp":"otpauth://totp/Work:alex?secret=JBSWY3DPEHPK3PXP&issuer=Work"}},
            {"name":"no otp","login":{}}
        ]}
        """)
        merge(fixture, issuer: "Work", issues: ["Row 2 — Missing OTP settings"])
    }

    func testTextLinksPreserveLineNumbersAcrossBlankLines() {
        let fixture = PickerFixture("""
        otpauth://totp/Mail:alex?issuer=Mail&secret=JBSWY3DPEHPK3PXP

        invalid link
        """, format: .text)
        merge(fixture, issuer: "Mail", issues: ["Row 3 — Invalid OTP link"])
    }

    func testGenericJSONReportsBadLinksWithoutDroppingTheValidEntry() {
        let fixture = PickerFixture("""
        {"codes":[
            {"uri":"invalid link"},
            {"otpauth":"otpauth://totp/Web:alex?issuer=Web&secret=JBSWY3DPEHPK3PXP"}
        ]}
        """)
        merge(fixture, issuer: "Web", issues: ["Row 1 — Invalid OTP link"])
    }

    func testEncryptedForeignFileIsRejectedWithoutReplacingTheVault() {
        let locked = PickerFixture(#"{"header":{"slots":[{}]},"db":{"entries":[]}}"#)
        reject(locked, message: "File is not in the correct format or is corrupted")
    }

    func testEmptyForeignImportListsRowsAndCannotBeConfirmed() {
        let invalid = PickerFixture(#"{"items":[{"name":"bad","login":{}}]}"#)
        reject(invalid, message: "Nothing to import\nRow 1 — Missing OTP settings")
    }

    private func select(_ fixture: PickerFixture) -> XCUIApplication {
        let app = launchApp(seedPassword: password, accounts: [sample], document: fixture)
        saveToLocalFiles(in: app)
        enterPassword(password, in: app)
        require(app.otherElements[A11y.row(sample.issuer, sample.name)], timeout: 12)
        settings(app)
        scrollAndTap(app.buttons[A11y.prefsImport], in: app)
        tap(app.buttons[A11y.importSubmit])
        chooseLocalFile(name: fixture.name, in: app)
        return app
    }

    @discardableResult
    private func merge(_ fixture: PickerFixture, issuer: String, parameters: String = "TOTP · SHA1 · 6 digits · 30 s",
                       issues: [String] = []) -> XCUIApplication {
        let app = select(fixture)
        let confirm = app.buttons[A11y.importConfirm]
        require(confirm, timeout: 10)
        require(app.staticTexts["New accounts — 1"])
        require(app.staticTexts["\(issuer) (alex)"])
        require(app.staticTexts["Skipped accounts — \(issues.count)"])
        for issue in issues { require(app.staticTexts[issue]) }
        XCTAssertFalse(app.switches[A11y.importUpdate].firstMatch.exists)
        scrollAndTap(confirm, in: app)
        require(app.alerts["Imported"])
        dismissAlert(button: "OK", in: app)
        goBack(app)
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
        let added = SeedAccount(name: "alex", issuer: issuer, secret: sample.secret)
        details(added, in: app)
        require(app.staticTexts[parameters])
        return app
    }

    private func reject(_ fixture: PickerFixture, message: String) {
        let app = select(fixture)
        require(app.alerts["Error"].staticTexts[message])
        dismissAlert(button: "OK", in: app)
        XCTAssertFalse(app.buttons[A11y.importConfirm].exists)
        goBack(app)
        goBack(app)
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
        XCTAssertEqual(app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH 'row.'")).count, 1)
    }
}
#endif
