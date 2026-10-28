import XCTest

@MainActor
final class ScenariosUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testU1Onboarding() {
        let app = launchApp()
        let submit = app.buttons[A11y.loginSubmit]
        XCTAssertTrue(submit.waitForExistence(timeout: 10))
        XCTAssertFalse(submit.isEnabled)
        typeSecure("short", into: app.secureTextFields[A11y.loginPassword])
        XCTAssertTrue(app.staticTexts[A11y.loginPolicy].waitForExistence(timeout: 2))
        typeSecure("correct horse battery", into: app.secureTextFields[A11y.loginConfirm])
        XCTAssertFalse(submit.isEnabled)
        let confirm = app.secureTextFields[A11y.loginConfirm]
        confirm.tap()
        confirm.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 24))
        typeSecure("correct horse battery", into: confirm)
        XCTAssertTrue(submit.isEnabled)
        submit.tap()
        XCTAssertTrue(app.staticTexts[A11y.listEmpty].waitForExistence(timeout: 15))
    }

    func testU2PasswordLogin() {
        let app = launchApp(seedPassword: "correct horse battery", accounts: [sample("GitHub", "alice"), sample("Mail", "bob")])
        let password = app.secureTextFields[A11y.loginPassword]
        XCTAssertTrue(password.waitForExistence(timeout: 10))
        typeSecure("wrong password!!", into: password)
        app.buttons[A11y.loginSubmit].tap()
        dismissAlert(button: "Retry", in: app)
        typeSecure("correct horse battery", into: password)
        app.buttons[A11y.loginSubmit].tap()
        XCTAssertTrue(app.otherElements[A11y.row("GitHub", "alice")].waitForExistence(timeout: 15))
        XCTAssertTrue(app.otherElements[A11y.row("Mail", "bob")].exists)
    }

    func testU3Biometrics() {
        let success = launchApp(seedPassword: "correct horse battery", accounts: [sample("GitHub", "alice")], biometrics: .success)
        XCTAssertTrue(success.otherElements[A11y.row("GitHub", "alice")].waitForExistence(timeout: 15))
        success.terminate()
        let failure = launchApp(seedPassword: "correct horse battery", biometrics: .failure)
        XCTAssertTrue(failure.buttons[A11y.loginBiometricRetry].waitForExistence(timeout: 10))
        XCTAssertTrue(failure.buttons[A11y.loginSubmit].exists)
    }

    func testU4AddAccount() {
        let app = unlocked()
        app.buttons[A11y.listAdd].tap()
        typeSecure("alice", into: app.textFields[A11y.addName])
        typeSecure("GitHub", into: app.textFields[A11y.addIssuer])
        typeSecure("JBSWY3DPEHPK3PXP", into: app.textFields[A11y.addSecret])
        app.buttons[A11y.addSave].tap()
        XCTAssertTrue(app.otherElements[A11y.row("GitHub", "alice")].waitForExistence(timeout: 5))
    }

    func testU16Banners() {
        let broken = launchApp(seedPassword: "correct horse battery", broken: 1)
        unlock(broken)
        XCTAssertTrue(broken.staticTexts[A11y.listUndecryptable].waitForExistence(timeout: 15))
        broken.terminate()
        let backup = launchApp(seedPassword: "correct horse battery", defaults: ["alreadyInited": true, "cloudSync": false])
        unlock(backup)
        XCTAssertTrue(backup.staticTexts[A11y.listBackup].waitForExistence(timeout: 15))
        backup.buttons[A11y.listBackupDismiss].tap()
        XCTAssertFalse(backup.staticTexts[A11y.listBackup].exists)
    }

    private func unlocked() -> XCUIApplication {
        let app = launchApp(seedPassword: "correct horse battery")
        unlock(app)
        return app
    }

    private func unlock(_ app: XCUIApplication) {
        let password = app.secureTextFields[A11y.loginPassword]
        XCTAssertTrue(password.waitForExistence(timeout: 10))
        typeSecure("correct horse battery", into: password)
        app.buttons[A11y.loginSubmit].tap()
        XCTAssertTrue(app.buttons[A11y.listAdd].waitForExistence(timeout: 15))
    }

    private func sample(_ issuer: String, _ name: String) -> SeedAccount {
        SeedAccount(name: name, issuer: issuer, secret: "JBSWY3DPEHPK3PXP")
    }
}
