#if !targetEnvironment(macCatalyst)
import XCTest

@MainActor
final class ScenariosUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testU1Onboarding() {
        let app = launchApp()
        let create = app.buttons[A11y.onboardingCreate]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        create.tap()

        let continueBtn = app.buttons[A11y.onboardingContinue]
        XCTAssertTrue(continueBtn.waitForExistence(timeout: 5))
        XCTAssertFalse(continueBtn.isEnabled)

        let password = app.secureTextFields[A11y.loginPassword]
        let confirm = app.secureTextFields[A11y.loginConfirm]
        typeSecure("short", into: password)
        XCTAssertTrue(app.staticTexts[A11y.loginPolicy].waitForExistence(timeout: 2))
        deleteText(in: password, count: 5)
        typeSecure("correct horse battery", into: password)
        typeSecure("correct horse stall", into: confirm)
        XCTAssertFalse(continueBtn.isEnabled)
        deleteText(in: confirm, count: "correct horse stall".count)
        typeSecure("correct horse battery", into: confirm)
        scrollTo(continueBtn, in: app)
        XCTAssertTrue(continueBtn.isEnabled)
        continueBtn.tap()

        let submit = app.buttons[A11y.loginSubmit]
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        XCTAssertTrue(submit.isEnabled)
        submit.tap()
        XCTAssertTrue(id(A11y.listEmpty, in: app).waitForExistence(timeout: 15))
    }

    func testOnboardingWelcomeAndRestoreSheet() {
        let app = launchApp()
        let restore = app.buttons[A11y.onboardingRestore]
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        restore.tap()

        XCTAssertTrue(app.buttons[A11y.onboardingRestoreCloud].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons[A11y.onboardingRestoreFile].exists)
        app.buttons["Close"].tap()

        let create = app.buttons[A11y.onboardingCreate]
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        create.tap()
        XCTAssertTrue(app.secureTextFields[A11y.loginPassword].waitForExistence(timeout: 5))
    }

    func testU2PasswordLogin() {
        let app = launchApp(seedPassword: "correct horse battery", accounts: [sample("GitHub", "alice"), sample("Mail", "bob")])
        let password = app.secureTextFields[A11y.loginPassword]
        XCTAssertTrue(password.waitForExistence(timeout: 10))
        typeSecure("wrong password!!", into: password)
        app.buttons[A11y.loginSubmit].tap()
        XCTAssertTrue(app.descendants(matching: .any)[A11y.loginInlineError].waitForExistence(timeout: 10))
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
        let switchBtn = failure.buttons[A11y.loginSwitchToPassword]
        XCTAssertTrue(switchBtn.exists)
        switchBtn.tap()
        XCTAssertTrue(failure.buttons[A11y.loginSubmit].waitForExistence(timeout: 5))
        typeSecure("correct horse battery", into: failure.secureTextFields[A11y.loginPassword])
        failure.buttons[A11y.loginSubmit].tap()
        XCTAssertTrue(failure.buttons[A11y.listAdd].firstMatch.waitForExistence(timeout: 15))
    }

    func testU4AddAccount() {
        let app = unlocked()
        id(A11y.listAdd, in: app).tap()
        let manual = id(A11y.addSheetManual, in: app)
        XCTAssertTrue(manual.waitForExistence(timeout: 5))
        manual.tap()
        typeSecure("alice", into: app.textFields[A11y.addName])
        typeSecure("GitHub", into: app.textFields[A11y.addIssuer])
        typeSecure("JBSWY3DPEHPK3PXP", into: app.textFields[A11y.addSecret])
        let save = id(A11y.addSave, in: app)
        scrollTo(save, in: app)
        save.tap()
        XCTAssertTrue(id(A11y.row("GitHub", "alice"), in: app).waitForExistence(timeout: 5))
    }

    func testU16Banners() {
        let broken = launchApp(seedPassword: "correct horse battery", broken: 1)
        unlock(broken)
        XCTAssertTrue(broken.staticTexts[A11y.listUndecryptable].waitForExistence(timeout: 15))
        broken.terminate()
        let backup = launchApp(seedPassword: "correct horse battery", defaults: ["alreadyInited": true, "cloudSync": false])
        unlock(backup)
        XCTAssertTrue(backup.buttons[A11y.listBackup].waitForExistence(timeout: 15))
        backup.buttons[A11y.listBackupDismiss].tap()
        XCTAssertFalse(backup.buttons[A11y.listBackup].exists)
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
        XCTAssertTrue(app.buttons[A11y.listAdd].firstMatch.waitForExistence(timeout: 20))
    }

    private func sample(_ issuer: String, _ name: String) -> SeedAccount {
        SeedAccount(name: name, issuer: issuer, secret: "JBSWY3DPEHPK3PXP")
    }
}
#endif
