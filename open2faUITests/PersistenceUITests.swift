#if !targetEnvironment(macCatalyst)
import XCTest

/// Relaunch the app process against one temporary SwiftData store per test.
/// The password is supplied only through the UI after the first launch.
@MainActor
final class PersistenceUITests: VaultUITestCase {
    private let vault = UUID()
    private let account = SeedAccount(name: "anna", issuer: "Acme", secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", type: "hotp")
    private let first = "7 5 5 2 2 4"
    private let second = "2 8 7 0 8 2"

    private var link: String {
        "otpauth://hotp/Acme:anna?issuer=Acme&secret=\(account.secret)&counter=0"
    }

    private func restart(_ previous: XCUIApplication, failFirstWrite: Bool = false) -> XCUIApplication {
        previous.terminate()
        XCTAssertTrue(previous.wait(for: .notRunning, timeout: 5))
        let app = launchApp(diskVault: vault, failFirstWrite: failFirstWrite)
        require(app.secureTextFields[A11y.loginPassword], timeout: 15)
        XCTAssertFalse(app.buttons[A11y.listAdd].exists)
        XCTAssertFalse(app.buttons[A11y.code(account.issuer, account.name)].exists)
        return app
    }

    private func reopen(_ previous: XCUIApplication, failFirstWrite: Bool = false) -> XCUIApplication {
        let app = restart(previous, failFirstWrite: failFirstWrite)
        enterPassword(password, in: app)
        require(app.buttons[A11y.listAdd], timeout: 15)
        return app
    }

    private func openExistingVault(failFirstWrite: Bool = true) -> XCUIApplication {
        // Seed in a separate process. The simulated disk error applies to the
        // first user change, never to creating the fixture or to opening it.
        let initial = launchApp(seedPassword: password, accounts: [account], diskVault: vault)
        require(initial.secureTextFields[A11y.loginPassword], timeout: 15)
        let app = reopen(initial, failFirstWrite: failFirstWrite)
        checkCode(first, in: app)
        return app
    }

    private func checkCode(_ expected: String, name: String = "anna", in app: XCUIApplication,
                           file: StaticString = #filePath, line: UInt = #line) {
        let rows = app.buttons.matching(identifier: A11y.code(account.issuer, name))
        require(rows.firstMatch, file: file, line: line)
        XCTAssertEqual(rows.count, 1, file: file, line: line)
        XCTAssertEqual(rows.firstMatch.value as? String, expected, file: file, line: line)
    }

    private func acknowledgeWriteError(_ app: XCUIApplication,
                                       file: StaticString = #filePath, line: UInt = #line) {
        let alert = app.alerts.firstMatch
        require(alert.staticTexts["Not enough space to save changes. Free up space and try again."], file: file, line: line)
        XCTAssertFalse(alert.staticTexts["Cannot encrypt"].exists, file: file, line: line)
        dismissAlert(button: "OK", in: app)
    }

    func testNewVaultPreservesMaskingAndAdvancedCounterAcrossColdLaunch() {
        let app = launchApp(clipboard: link, diskVault: vault)
        tap(app.buttons[A11y.onboardingCreate])
        typeSecure(password, into: app.secureTextFields[A11y.loginPassword])
        typeSecure(password, into: app.secureTextFields[A11y.loginConfirm])
        scrollAndTap(app.buttons[A11y.onboardingContinue], in: app)
        tap(app.buttons[A11y.loginSubmit])
        require(id(A11y.listEmpty, in: app), timeout: 15)
        selectAddMethod(A11y.addSheetClipboard, in: app)
        tap(app.buttons[A11y.addSave])
        checkCode(first, in: app)
        tap(app.buttons[A11y.advanceHOTP])
        checkCode(second, in: app)
        settings(app)
        tapSwitch(A11y.prefsHide, in: app)
        checkSwitch(A11y.prefsHide, true, in: app)
        goBack(app)
        checkCode("Hidden", in: app)

        let restored = reopen(app)
        checkCode("Hidden", in: restored)
        capture("Cold-Launch-Masked")
        settings(restored)
        checkSwitch(A11y.prefsHide, true, in: restored)
        tapSwitch(A11y.prefsHide, in: restored)
        goBack(restored)
        checkCode(second, in: restored)
    }

    func testColdLaunchRejectsPreviousPasswordAndPreservesAccount() {
        let app = openExistingVault(failFirstWrite: false)
        let replacement = "new master key 29"
        settings(app)
        tap(app.buttons[A11y.prefsChange])
        typeSecure(password, into: app.secureTextFields[A11y.changeCurrent])
        typeSecure(replacement, into: app.secureTextFields[A11y.changeNew])
        typeSecure(replacement, into: app.secureTextFields[A11y.changeConfirm])
        scrollAndTap(app.buttons[A11y.changeSubmit], in: app)
        require(app.buttons[A11y.prefsChange], timeout: 15)
        let locked = restart(app)
        enterPassword(password, in: locked)
        require(id(A11y.loginInlineError, in: locked))
        XCTAssertFalse(locked.buttons[A11y.listAdd].exists)
        enterPassword(replacement, in: locked)
        require(locked.buttons[A11y.listAdd], timeout: 15)
        checkCode(first, in: locked)
    }

    func testFailedConfirmationRetainsDraftAndRetryCreatesExactlyOneAccount() {
        let app = launchApp(seedPassword: password, clipboard: link, diskVault: vault, failFirstWrite: true)
        enterPassword(password, in: app)
        require(id(A11y.listEmpty, in: app), timeout: 15)
        selectAddMethod(A11y.addSheetClipboard, in: app)
        typeSecure("Work", into: app.textFields[A11y.addTags])
        scrollAndTap(app.buttons[A11y.addSave], in: app)
        require(app.alerts.firstMatch)
        capture("Confirm-Write-Error")
        acknowledgeWriteError(app)
        XCTAssertEqual(app.textFields[A11y.addTags].value as? String, "Work")
        scrollAndTap(app.buttons[A11y.addSave], in: app)
        checkCode(first, in: app)
        let restored = reopen(app)
        require(restored.buttons[A11y.filterPill("Work")])
        checkCode(first, in: restored)
    }

    func testFailedCounterAdvanceDoesNotConsumeACodeOrSkipOneAfterRetry() {
        let app = openExistingVault()
        tap(app.buttons[A11y.advanceHOTP])
        acknowledgeWriteError(app)
        checkCode(first, in: app)
        let restored = reopen(app)
        checkCode(first, in: restored)
        tap(restored.buttons[A11y.advanceHOTP])
        checkCode(second, in: restored)
        checkCode(second, in: reopen(restored))
    }

    func testFailedSaveKeepsEditedNameForRetryAndPersistsOnlyTheNewName() {
        let app = openExistingVault()
        details(account, in: app)
        tap(app.buttons[A11y.detailEdit])
        let field = app.textFields[A11y.editName]
        require(field)
        deleteText(in: field, count: account.name.count)
        typeSecure("Office", into: field)
        tap(app.buttons[A11y.editSave])
        acknowledgeWriteError(app)
        XCTAssertEqual(field.value as? String, "Office")
        tap(app.buttons[A11y.editSave])
        require(app.staticTexts["Office"])
        goBack(app)
        checkCode(first, name: "Office", in: app)
        let restored = reopen(app)
        checkCode(first, name: "Office", in: restored)
        XCTAssertFalse(restored.buttons[A11y.code(account.issuer, account.name)].exists)
    }

    func testFailedPinDoesNotClaimSuccessAndCanBeRetried() {
        let app = openExistingVault()
        details(account, in: app)
        let pin = app.buttons[A11y.detailPin]
        tap(pin)
        acknowledgeWriteError(app)
        XCTAssertEqual(pin.label, "Favorite")
        tap(pin)
        XCTAssertEqual(pin.label, "Unfavorite")
        let restored = reopen(app)
        details(account, in: restored)
        require(restored.buttons[A11y.detailPin])
        XCTAssertEqual(restored.buttons[A11y.detailPin].label, "Unfavorite")
    }

    func testFailedDeletionInEditorCanBeAbandonedWithoutLosingTheOriginal() {
        let app = openExistingVault()
        details(account, in: app)
        tap(app.buttons[A11y.detailEdit])
        scrollAndTap(app.buttons[A11y.editDelete], in: app)
        dismissAlert(button: "Delete", in: app)
        acknowledgeWriteError(app)
        tap(app.buttons["Cancel"])
        require(app.buttons[A11y.detailCopy])
        goBack(app)
        checkCode(first, in: app)
        checkCode(first, in: reopen(app))
    }

    func testFailedDetailDeletionKeepsAccountUntilAnotherConfirmedAttempt() async throws {
        let app = openExistingVault()
        details(account, in: app)
        let delete = app.buttons[A11y.detailDelete]
        scrollAndTap(delete, in: app)
        dismissAlert(button: "Delete", in: app)
        acknowledgeWriteError(app)
        require(app.buttons[A11y.detailCopy])
        XCTAssertEqual(id(A11y.detailCode, in: app).value as? String, first)
        scrollAndTap(delete, in: app)
        dismissAlert(button: "Delete", in: app)
        try await checkReturnAfterDeletion(app)
        let restored = reopen(app)
        require(id(A11y.listEmpty, in: restored))
        XCTAssertFalse(restored.buttons[A11y.code(account.issuer, account.name)].exists)
    }

    private func previewBackup(in app: XCUIApplication) {
        require(app.staticTexts["Example.o2fa"], timeout: 15)
        typeSecure(password, into: app.secureTextFields[A11y.importPassword])
        scrollAndTap(app.buttons[A11y.importSubmit], in: app)
        require(app.staticTexts["Archive (anna)"], timeout: 15)
        scrollAndTap(app.buttons[A11y.importConfirm], in: app)
    }

    func testFailedFirstRestoreLeavesNoPartialVaultAfterColdLaunch() {
        let app = launchApp(incomingBackup: .sample, diskVault: vault, failFirstWrite: true)
        previewBackup(in: app)
        acknowledgeWriteError(app)
        require(app.buttons[A11y.importConfirm])
        XCTAssertFalse(app.alerts["Open2FA"].exists)
        app.terminate()
        let next = launchApp(diskVault: vault)
        require(next.buttons[A11y.onboardingCreate], timeout: 15)
        require(next.buttons[A11y.onboardingRestore])
        XCTAssertFalse(next.secureTextFields[A11y.loginPassword].exists)
        XCTAssertFalse(next.buttons[A11y.code("Archive", "anna")].exists)
    }

    func testFailedMergeRetainsPreviewAndRetryPersistsBothAccountsOnce() {
        let initial = launchApp(seedPassword: password, accounts: [sample], diskVault: vault)
        require(initial.secureTextFields[A11y.loginPassword], timeout: 15)
        initial.terminate()
        let app = launchApp(incomingBackup: .sample, diskVault: vault, failFirstWrite: true)
        enterPassword(password, in: app)
        previewBackup(in: app)
        acknowledgeWriteError(app)
        let confirm = app.buttons[A11y.importConfirm]
        require(confirm)
        XCTAssertTrue(confirm.isEnabled)
        scrollAndTap(confirm, in: app)
        tap(app.alerts["Imported"].buttons["OK"])
        require(app.buttons[A11y.code("Archive", "anna")])
        let restored = reopen(app)
        let archive = restored.buttons.matching(identifier: A11y.code("Archive", "anna"))
        require(archive.firstMatch)
        XCTAssertEqual(archive.count, 1)
        XCTAssertEqual(archive.firstMatch.value as? String, second)
        XCTAssertEqual(restored.buttons.matching(identifier: A11y.code(sample.issuer, sample.name)).count, 1)
    }
}
#endif
