#if targetEnvironment(macCatalyst)
import XCTest

@MainActor
final class CatalystUITests: XCTestCase {
    private func workspace() -> XCUIApplication {
        continueAfterFailure = false
        let app = launchApp(seedPassword: "correct horse battery", accounts: [
            SeedAccount(name: "alice", issuer: "Alpha", secret: "JBSWY3DPEHPK3PXP", type: "hotp", favorite: true),
            SeedAccount(name: "bob", issuer: "Beta", secret: "JBSWY3DPEHPK3PXP", tags: ["Work"])
        ], biometrics: .success)
        let add = app.buttons[A11y.listAdd].firstMatch
        if !add.waitForExistence(timeout: 12) {
            let shield = app.descendants(matching: .any)[A11y.privacyCover].firstMatch
            XCTFail(shield.exists
                    ? "The privacy screen is active. Stop screen recording before running Mac UI tests."
                    : "Could not open the desktop workspace")
        }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        return app
    }

    func testSidebarFiltersAndInspector() {
        let app = workspace()
        let alpha = app.descendants(matching: .any)[A11y.row("Alpha", "alice")].firstMatch
        let beta = app.descendants(matching: .any)[A11y.row("Beta", "bob")].firstMatch
        XCTAssertTrue(alpha.exists && beta.exists)
        app.buttons[A11y.sidebarPinned].click()
        XCTAssertTrue(beta.waitForNonExistence(timeout: 4))
        app.buttons[A11y.toggleInspector].click()
        let copy = app.buttons[A11y.detailCopy]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        app.buttons[A11y.sidebarTag("Work")].click()
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5))
        XCTAssertTrue(beta.waitForExistence(timeout: 5))
        XCTAssertFalse(alpha.exists)
    }

    func testKeyboardFiltersInspectorAndPreferences() {
        let app = workspace()
        let alpha = app.descendants(matching: .any)[A11y.row("Alpha", "alice")].firstMatch
        let beta = app.descendants(matching: .any)[A11y.row("Beta", "bob")].firstMatch
        XCTAssertTrue(alpha.exists && beta.exists)
        app.windows["SceneWindow"].typeKey("2", modifierFlags: .command)
        XCTAssertTrue(beta.waitForNonExistence(timeout: 5))
        XCTAssertTrue(alpha.exists)
        app.windows["SceneWindow"].typeKey("1", modifierFlags: .command)
        XCTAssertTrue(beta.waitForExistence(timeout: 5))
        app.windows["SceneWindow"].typeKey("i", modifierFlags: .command)
        XCTAssertTrue(app.buttons[A11y.detailCopy].waitForExistence(timeout: 5))
        app.windows["SceneWindow"].typeKey("i", modifierFlags: .command)
        XCTAssertTrue(app.buttons[A11y.detailCopy].waitForNonExistence(timeout: 5))
        app.windows["SceneWindow"].typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.buttons[A11y.prefsTimeout].waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.click()
        XCTAssertTrue(app.buttons[A11y.prefsTimeout].waitForNonExistence(timeout: 5))
    }

    func testCopyShortcutUsesSingleVisibleAccount() {
        let app = workspace()
        let beta = app.descendants(matching: .any)[A11y.row("Beta", "bob")].firstMatch
        XCTAssertTrue(beta.exists)
        app.buttons[A11y.sidebarPinned].click()
        XCTAssertTrue(beta.waitForNonExistence(timeout: 5))
        app.windows["SceneWindow"].typeKey("c", modifierFlags: .command)
        let copied = app.descendants(matching: .any)[A11y.copiedToast].firstMatch
        XCTAssertTrue(copied.waitForExistence(timeout: 3))
        XCTAssertTrue(copied.waitForNonExistence(timeout: 5))
    }

    func testKeyboardSearchAndAdd() {
        let app = workspace()
        let search = app.descendants(matching: .any)[A11y.dockSearch].firstMatch
        let bob = app.descendants(matching: .any)[A11y.row("Beta", "bob")].firstMatch
        XCTAssertTrue(search.exists && bob.exists)
        app.windows["SceneWindow"].typeKey("f", modifierFlags: .command)
        search.typeText("alice")
        XCTAssertEqual(search.value as? String, "alice")
        XCTAssertTrue(bob.waitForNonExistence(timeout: 5))
        app.buttons["Clear search"].click()
        XCTAssertTrue(bob.waitForExistence(timeout: 5))
        app.windows["SceneWindow"].typeKey("n", modifierFlags: .command)
        let manual = app.buttons[A11y.addSheetManual]
        XCTAssertTrue(manual.waitForExistence(timeout: 5))
        manual.click()
        let name = app.textFields[A11y.addName]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        let submit = app.buttons[A11y.addSubmit].firstMatch
        XCTAssertFalse(submit.isEnabled)
        name.click()
        name.typeText("carol")
        let secret = app.textFields[A11y.addSecret]
        secret.click()
        secret.typeText("JBSWY3DPEHPK3PXP")
        XCTAssertTrue(submit.isEnabled)
        submit.click()
        XCTAssertTrue(app.descendants(matching: .any)[A11y.row("", "carol")].firstMatch.waitForExistence(timeout: 5))
    }

    func testManualLockWaitsForExplicitAuthentication() {
        let app = workspace()
        app.windows["SceneWindow"].typeKey("l", modifierFlags: .command)
        let retry = app.buttons[A11y.loginBiometricRetry]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons[A11y.listAdd].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)[A11y.row("Alpha", "alice")].firstMatch.exists)
        retry.click()
        XCTAssertTrue(app.buttons[A11y.listAdd].firstMatch.waitForExistence(timeout: 5))
    }
}
#endif
