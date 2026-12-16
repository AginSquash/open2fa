#if targetEnvironment(simulator)
import XCTest

/// Exercise desktop SwiftUI in a narrow window. Native Mac input and
/// window management are separate from these simulator checks.
@MainActor
final class DesktopLayoutUITests: VaultUITestCase {
    func testPasswordAndManualEntryReceiveKeyboardFocusWithoutATap() {
        let app = launchApp(seedPassword: password, desktopLayout: true)
        let keyboard = app.keyboards.firstMatch
        let login = app.secureTextFields[A11y.loginPassword]
        require(login, timeout: 12)
        require(keyboard)
        login.typeText(password + "\n")
        require(id(A11y.listEmpty, in: app), timeout: 12)
        tap(app.buttons[A11y.listAdd])
        require(app.buttons[A11y.addSheetManual])
        XCTAssertFalse(app.buttons[A11y.addSheetScanQR].exists)
        XCTAssertTrue(app.buttons[A11y.addSheetImageQR].label.contains("Choose an image file"))
        tap(app.buttons[A11y.addSheetManual])
        let name = app.textFields[A11y.addName]
        require(name)
        require(keyboard)
        name.typeText("alice\n")
        XCTAssertEqual(name.value as? String, "alice")
        app.textFields[A11y.addSecret].typeText(sample.secret + "\n")
        let account = app.otherElements[A11y.row("", "alice")]
        require(account)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertFalse(name.exists)
    }

    func testChooseAnImageFileAndConfirmItsCounter() {
        let fixture = PickerFixture("otpauth://hotp/Acme:anna?issuer=Acme&secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&counter=1",
                                    format: .qrImage)
        let app = launchApp(seedPassword: password, document: fixture, desktopLayout: true)
        saveToLocalFiles(in: app)
        enterPassword(password, in: app)
        selectAddMethod(A11y.addSheetImageQR, in: app)
        chooseLocalFile(name: fixture.name, in: app)
        require(app.textFields[A11y.addName])
        XCTAssertEqual(app.textFields[A11y.addName].value as? String, "anna")
        XCTAssertEqual(app.textFields[A11y.addIssuer].value as? String, "Acme")
        scrollAndTap(app.buttons[A11y.addSave], in: app)
        let code = id(A11y.code("Acme", "anna"), in: app)
        require(code)
        XCTAssertEqual(code.value as? String, "2 8 7 0 8 2")
        tap(app.buttons[A11y.advanceHOTP])
        XCTAssertEqual(code.value as? String, "3 5 9 1 5 2")
    }

    func testNarrowWindowKeepsCardsAndSettingsInsideTheWindow() {
        let other = SeedAccount(name: "bob", issuer: "Beta", secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                                type: "hotp", favorite: true)
        let app = launchApp(seedPassword: password, accounts: [sample, other], biometrics: .success,
                            desktopLayout: true)
        let preferences = app.buttons[A11y.listPreferences]
        require(preferences, timeout: 12)
        XCTAssertFalse(app.buttons[A11y.sidebarAll].exists)
        tap(app.buttons[A11y.listBackupDismiss])
        let timer = app.otherElements[A11y.row(sample.issuer, sample.name)]
        let counter = app.otherElements[A11y.row(other.issuer, other.name)]
        require(timer)
        require(counter)
        capture("Desktop-Narrow")
        for element in [timer, counter, preferences, app.buttons[A11y.listAdd], app.buttons[A11y.toggleInspector],
                        id(A11y.dockSearch, in: app), app.buttons[A11y.advanceHOTP]] {
            XCTAssertGreaterThanOrEqual(element.frame.minX, app.frame.minX)
            XCTAssertLessThanOrEqual(element.frame.maxX, app.frame.maxX)
        }
        XCTAssertFalse(timer.frame.intersects(counter.frame))
        let code = id(A11y.code(other.issuer, other.name), in: app)
        let advance = app.buttons[A11y.advanceHOTP]
        XCTAssertLessThanOrEqual(advance.frame.maxX, code.frame.minX)
        XCTAssertEqual(code.value as? String, "7 5 5 2 2 4")
        tap(advance)
        XCTAssertEqual(code.value as? String, "2 8 7 0 8 2")
        XCTAssertFalse(id(A11y.copiedToast, in: app).exists)
        settings(app)
        tap(app.buttons["Done"])
        require(counter)
        require(timer)
    }
}
#endif
