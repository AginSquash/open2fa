import XCTest

@MainActor
final class MoreUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testU5HOTP() {
        let app = unlocked()
        id(A11y.listAdd, in: app).tap()
        typeSecure("hot", into: app.textFields[A11y.addName])
        typeSecure("JBSWY3DPEHPK3PXP", into: app.textFields[A11y.addSecret])
        let type = id(A11y.addType, in: app)
        scrollTo(type, in: app)
        type.tap()
        let hotp = app.buttons["HOTP"]
        XCTAssertTrue(hotp.waitForExistence(timeout: 3))
        hotp.tap()
        XCTAssertTrue(app.textFields[A11y.addCounter].waitForExistence(timeout: 3))
        let save = id(A11y.addSave, in: app)
        scrollTo(save, in: app)
        save.tap()
        let row = id(A11y.row("", "hot"), in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1)
        id(A11y.menuNext, in: app).tap()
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
        let tags = app.textFields[A11y.editTags]
        scrollTo(tags, in: app)
        typeSecure("work, mail", into: tags)
        let save = id(A11y.editSave, in: app)
        scrollTo(save, in: app)
        save.tap()
        let renamed = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "alice2")).firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: 5))
    }

    func testU9CopyAndU10Hide() {
        let app = unlocked(accounts: [SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")])
        let code = app.buttons[A11y.row("GitHub", "alice")]
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        code.tap()
        let copied = app.staticTexts["Copied!"]
        XCTAssertTrue(copied.waitForExistence(timeout: 2))
        XCTAssertTrue(copied.isHittable)
        id(A11y.listPreferences, in: app).tap()
        tapSwitch(A11y.prefsHide, in: app)
        app.buttons["BackButton"].tap()
        let hidden = app.buttons[A11y.row("GitHub", "alice")]
        XCTAssertTrue(hidden.waitForExistence(timeout: 5))
        XCTAssertEqual(hidden.value as? String, "Hidden")
    }

    func testU11LockTimeout() {
        let quick = launchApp(seedPassword: "correct horse battery", lockTimeout: 0)
        unlock(quick)
        XCUIDevice.shared.press(.home)
        wait(1)
        quick.activate()
        XCTAssertTrue(quick.secureTextFields[A11y.loginPassword].waitForExistence(timeout: 10))
        quick.terminate()
        let slow = launchApp(seedPassword: "correct horse battery", lockTimeout: 60)
        unlock(slow)
        XCUIDevice.shared.press(.home)
        slow.activate()
        XCTAssertTrue(id(A11y.listAdd, in: slow).waitForExistence(timeout: 10))
    }

    func testU12ChangePassword() {
        let app = unlocked()
        id(A11y.listPreferences, in: app).tap()
        id(A11y.prefsChange, in: app).tap()
        typeSecure("wrong password!!", into: app.secureTextFields[A11y.changeCurrent])
        typeSecure("correct horse battery", into: app.secureTextFields[A11y.changeNew])
        typeSecure("correct horse battery", into: app.secureTextFields[A11y.changeConfirm])
        app.buttons[A11y.changeSubmit].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 15))
        app.alerts.buttons["OK"].tap()
    }

    func testU13Export() {
        let app = unlocked(accounts: [SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")])
        id(A11y.listPreferences, in: app).tap()
        id(A11y.prefsExport, in: app).tap()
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
        XCTAssertTrue(app.buttons[A11y.listAdd].firstMatch.waitForExistence(timeout: 20))
    }

    func testU15CloudSettings() {
        let foreign = unlocked(cloud: .foreignVault)
        id(A11y.listPreferences, in: foreign).tap()
        XCTAssertTrue(foreign.buttons["Delete data from iCloud"].waitForExistence(timeout: 10))
        tapSwitch(A11y.prefsSync, in: foreign)
        let alert = foreign.alerts["iCloud already has a vault"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        XCTAssertFalse(alert.buttons["Merge with iCloud"].exists)
        alert.buttons["Cancel"].tap()
        foreign.terminate()
        let same = unlocked(cloud: .sameVault)
        id(A11y.listPreferences, in: same).tap()
        XCTAssertTrue(same.buttons["Delete data from iCloud"].waitForExistence(timeout: 10))
        tapSwitch(A11y.prefsSync, in: same)
        XCTAssertTrue(same.alerts.buttons["Merge with iCloud"].waitForExistence(timeout: 10))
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
        XCTAssertTrue(app.buttons[A11y.listAdd].firstMatch.waitForExistence(timeout: 20))
    }

    private func wait(_ seconds: TimeInterval) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(value: false), object: nil)
        _ = XCTWaiter.wait(for: [expectation], timeout: seconds)
    }
}
