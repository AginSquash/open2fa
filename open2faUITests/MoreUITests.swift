import XCTest

@MainActor
final class MoreUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testU5HOTP() {
        let app = unlocked()
        app.buttons[A11y.listAdd].tap()
        typeSecure("hot", into: app.textFields[A11y.addName])
        app.pickers[A11y.addType].pickerWheels.firstMatch.adjust(toPickerWheelValue: "HOTP")
        XCTAssertTrue(app.textFields[A11y.addCounter].waitForExistence(timeout: 3))
        typeSecure("JBSWY3DPEHPK3PXP", into: app.textFields[A11y.addSecret])
        app.buttons[A11y.addSave].tap()
        let row = app.otherElements[A11y.row("", "hot")]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1)
        app.buttons[A11y.menuNext].tap()
    }

    func testU6Search() {
        let app = launchApp(seedPassword: "correct horse battery", accounts: [
            SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP"),
            SeedAccount(name: "bob", issuer: "Mail", secret: "JBSWY3DPEHPK3PXP", tags: ["work"]),
            SeedAccount(name: "cara", issuer: "Bank", secret: "JBSWY3DPEHPK3PXP")
        ])
        unlock(app)
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("GitHub")
        XCTAssertTrue(app.otherElements[A11y.row("GitHub", "alice")].waitForExistence(timeout: 3))
        XCTAssertFalse(app.otherElements[A11y.row("Bank", "cara")].exists)
    }

    func testU7FavoriteAndDelete() {
        let app = unlocked(accounts: [SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")])
        let row = app.otherElements[A11y.row("GitHub", "alice")]
        row.press(forDuration: 1)
        app.buttons[A11y.menuFavorite].tap()
        row.press(forDuration: 1)
        app.buttons[A11y.menuDelete].tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(row.exists)
        row.press(forDuration: 1)
        app.buttons[A11y.menuDelete].tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertFalse(row.waitForExistence(timeout: 2))
    }

    func testU8Edit() {
        let app = unlocked(accounts: [SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")])
        app.otherElements[A11y.row("GitHub", "alice")].press(forDuration: 1)
        app.buttons[A11y.menuEdit].tap()
        let name = app.textFields[A11y.editName]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("2")
        typeSecure("work, mail", into: app.textFields[A11y.editTags])
        app.buttons[A11y.editSave].tap()
        XCTAssertTrue(app.staticTexts["alice2"].waitForExistence(timeout: 5))
    }

    func testU9CopyAndU10Hide() {
        let app = unlocked(accounts: [SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")])
        app.otherElements[A11y.codeID("GitHub", "alice")].tap()
        XCTAssertTrue(app.staticTexts["Copied!"].waitForExistence(timeout: 2))
        app.buttons["Preferences"].tap()
        app.switches[A11y.prefsHide].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["••••••"].waitForExistence(timeout: 3))
    }

    func testU11LockTimeout() {
        let quick = launchApp(seedPassword: "correct horse battery", lockTimeout: 0)
        unlock(quick)
        XCUIDevice.shared.press(.home)
        quick.activate()
        XCTAssertTrue(quick.secureTextFields[A11y.loginPassword].waitForExistence(timeout: 10))
        quick.terminate()
        let slow = launchApp(seedPassword: "correct horse battery", lockTimeout: 60)
        unlock(slow)
        XCUIDevice.shared.press(.home)
        slow.activate()
        XCTAssertTrue(slow.buttons[A11y.listAdd].waitForExistence(timeout: 10))
    }

    func testU12ChangePassword() {
        let app = unlocked()
        app.buttons["Preferences"].tap()
        app.buttons[A11y.prefsChange].tap()
        typeSecure("wrong password!!", into: app.secureTextFields[A11y.changeCurrent])
        typeSecure("correct horse battery", into: app.secureTextFields[A11y.changeNew])
        typeSecure("correct horse battery", into: app.secureTextFields[A11y.changeConfirm])
        app.buttons[A11y.changeSubmit].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 15))
        app.alerts.buttons["OK"].tap()
    }

    func testU13Export() {
        let app = unlocked(accounts: [SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")])
        app.buttons["Preferences"].tap()
        app.buttons[A11y.prefsExport].tap()
        typeSecure("wrong password!!", into: app.secureTextFields[A11y.exportPassword])
        app.buttons[A11y.exportSubmit].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10))
    }

    func testU14CloudOnboarding() {
        let app = launchApp(cloud: .sameVault)
        XCTAssertTrue(app.buttons[A11y.cloudRestore].waitForExistence(timeout: 10))
        app.buttons[A11y.cloudRestore].tap()
        let password = app.secureTextFields[A11y.loginPassword]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        typeSecure("correct horse battery", into: password)
        app.buttons[A11y.loginSubmit].tap()
        XCTAssertTrue(app.buttons[A11y.listAdd].waitForExistence(timeout: 20))
    }

    func testU15CloudSettings() {
        let foreign = unlocked(cloud: .foreignVault)
        foreign.buttons["Preferences"].tap()
        foreign.switches[A11y.prefsSync].tap()
        let alert = foreign.alerts["iCloud already has a vault"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertFalse(alert.buttons["Merge with iCloud"].exists)
        alert.buttons["Cancel"].tap()
        foreign.terminate()
        let same = unlocked(cloud: .sameVault)
        same.buttons["Preferences"].tap()
        same.switches[A11y.prefsSync].tap()
        XCTAssertTrue(same.alerts.buttons["Merge with iCloud"].waitForExistence(timeout: 5))
    }

    private func unlocked(accounts: [SeedAccount] = [], cloud: CloudMode = .off) -> XCUIApplication {
        let app = launchApp(seedPassword: "correct horse battery", accounts: accounts, cloud: cloud)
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
}
