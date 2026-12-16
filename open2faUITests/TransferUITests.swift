#if !targetEnvironment(macCatalyst)
import XCTest

@MainActor
final class TransferUITests: VaultUITestCase {
    // Google migration payload with one new Mail TOTP and an update to Bank HOTP #25.
    private let migration = "otpauth-migration://offline?data=CioKFDEyMzQ1Njc4OTAxMjM0NTY3ODkwEgRhbm5hGgRNYWlsIAEoATACOAAKHwoKSGVsbG8h3q2+7xIDYm9iGgRCYW5rIAEoATABOBk="

    func testGoogleImportRequiresExplicitCounterSelection() {
        let bank = SeedAccount(name: "bob", issuer: "Bank", secret: sample.secret, type: "hotp", counter: 1)
        let app = openVault([bank], clipboard: migration)
        selectAddMethod(A11y.addSheetClipboard, in: app)
        let confirm = app.buttons[A11y.importConfirm]
        require(confirm)
        require(app.staticTexts["Mail (anna)"])
        checkSwitch(A11y.importUpdate, false, in: app)
        XCTAssertFalse(app.secureTextFields[A11y.importPassword].exists)
        tapSwitch(A11y.importUpdate, in: app)
        checkSwitch(A11y.importUpdate, true, in: app)
        require(app.staticTexts["Updated accounts — 1"])
        capture("Google-Review")
        scrollAndTap(confirm, in: app)
        dismissAlert(button: "OK", in: app)
        require(app.otherElements[A11y.row("Mail", "anna")])
        details(bank, in: app)
        require(app.staticTexts["HOTP · #25"])
        goBack(app)
        selectAddMethod(A11y.addSheetClipboard, in: app)
        require(app.staticTexts["Duplicates — 2"])
        XCTAssertFalse(app.switches[A11y.importUpdate].firstMatch.exists)
        goBack(app)
        tap(app.buttons["Close"])
        XCTAssertEqual(app.otherElements.matching(identifier: A11y.row("Mail", "anna")).count, 1)
    }

    func testGoogleDeclinePreservesExistingCounter() {
        let bank = SeedAccount(name: "bob", issuer: "Bank", secret: sample.secret, type: "hotp", counter: 1)
        let app = openVault([bank], clipboard: migration)
        selectAddMethod(A11y.addSheetClipboard, in: app)
        checkSwitch(A11y.importUpdate, false, in: app)
        scrollAndTap(app.buttons[A11y.importConfirm], in: app)
        dismissAlert(button: "OK", in: app)
        require(app.otherElements[A11y.row("Mail", "anna")])
        details(bank, in: app)
        require(app.staticTexts["HOTP · #1"])
    }

    func testCancellingFileExportLeavesBackupReminderAndDateUnchanged() {
        let app = openVault([sample])
        let reminder = app.buttons[A11y.listBackup]
        require(reminder)
        settings(app)
        scrollAndTap(app.buttons[A11y.prefsExport], in: app)
        let field = app.secureTextFields[A11y.exportPassword]
        typeSecure(password, into: field)
        field.typeText("\n")
        let save = app.buttons["Save"]
        require(save, timeout: 15)
        let cancel = app.buttons["Cancel"].firstMatch
        // Files remembers the last export folder. On iOS 26 it puts Cancel
        // on the parent Browse screen when it reopens inside On My iPhone.
        if !cancel.exists {
            tap(app.buttons["Browse"].firstMatch)
        }
        tap(cancel)
        XCTAssertTrue(save.waitForNonExistence(timeout: 4))
        require(app.buttons[A11y.exportSubmit])
        XCTAssertFalse(app.alerts["Exported!"].exists)
        goBack(app)
        require(app.buttons[A11y.prefsExport])
        let saved = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Last backup:'")).firstMatch
        XCTAssertFalse(saved.exists)
        goBack(app)
        require(reminder)
    }

    func testRestoreFromFileAndCancelReturnsToWelcome() {
        let app = launchApp()
        tap(app.buttons[A11y.onboardingRestore])
        let file = app.buttons[A11y.onboardingRestoreFile]
        require(file)
        if !file.isHittable { app.buttons[A11y.onboardingRestoreCloud].swipeUp() }
        tap(file)
        require(app.secureTextFields[A11y.importPassword])
        require(app.buttons[A11y.importSubmit])
        XCTAssertFalse(app.buttons[A11y.importConfirm].exists)
        goBack(app)
        require(app.buttons[A11y.onboardingCreate])
    }

    func testDocumentRestoreRejectsWrongPasswordAndUsesNewVaultPassword() {
        let app = launchApp(lockTimeout: 0, incomingBackup: .sample)
        let read = app.buttons[A11y.importSubmit]
        let field = app.secureTextFields[A11y.importPassword]
        let confirm = app.buttons[A11y.importConfirm]
        require(app.staticTexts["Example.o2fa"], timeout: 15)
        typeSecure("oops", into: field)
        scrollAndTap(read, in: app)
        dismissAlert(button: "OK", in: app)
        XCTAssertFalse(confirm.exists)
        deleteText(in: field, count: 4)
        typeSecure(password, into: field)
        scrollAndTap(read, in: app)
        require(app.staticTexts["Archive (anna)"], timeout: 15)
        XCTAssertTrue(confirm.isEnabled)
        XCTAssertFalse(app.switches[A11y.importBiometric].firstMatch.isEnabled)
        let replacement = "restored master 53"
        let newPassword = app.secureTextFields[A11y.importNewPassword]
        typeSecure(replacement, into: newPassword)
        XCTAssertFalse(confirm.isEnabled)
        typeSecure(replacement, into: app.secureTextFields[A11y.importConfirmPassword])
        scrollAndTap(confirm, in: app)
        let notice = app.alerts["Open2FA"]
        require(notice.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Accounts imported — 1'")).firstMatch)
        tap(notice.buttons["OK"])
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 3))
        let code = app.buttons[A11y.code("Archive", "anna")]
        require(code)
        XCTAssertEqual(code.value as? String, "2 8 7 0 8 2")
        leaveAndReturn(app)
        enterPassword(replacement, in: app)
        require(code, timeout: 12)
    }

    func testIncomingDocumentWaitsForUnlockAndMergesOnlyOnConfirmation() {
        let app = launchApp(seedPassword: password, accounts: [sample], incomingBackup: .sample)
        require(app.secureTextFields[A11y.loginPassword], timeout: 15)
        XCTAssertFalse(app.staticTexts["Example.o2fa"].exists)
        enterPassword(password, in: app)
        let field = app.secureTextFields[A11y.importPassword]
        require(field, timeout: 12)
        typeSecure(password, into: field)
        let read = app.buttons[A11y.importSubmit]
        scrollAndTap(read, in: app)
        let confirm = app.buttons[A11y.importConfirm]
        require(confirm, timeout: 12)
        XCTAssertFalse(app.secureTextFields[A11y.importNewPassword].exists)
        deleteText(in: field, count: password.count)
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Archive (anna)"].exists)
        typeSecure(password, into: field)
        scrollAndTap(read, in: app)
        require(confirm, timeout: 12)
        scrollAndTap(confirm, in: app)
        tap(app.alerts["Imported"].buttons["OK"])
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 3))
        require(app.otherElements[A11y.row("Archive", "anna")])
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
    }

    func testConflictingCopiesInAnEncryptedFileAreListedAndExcludedFromTheMerge() {
        let app = launchApp(seedPassword: password, accounts: [sample], incomingBackup: .conflicting)
        enterPassword(password, in: app)
        typeSecure(password, into: app.secureTextFields[A11y.importPassword])
        scrollAndTap(app.buttons[A11y.importSubmit], in: app)
        require(app.staticTexts["New accounts — 1"], timeout: 12)
        require(app.staticTexts["Skipped accounts — 2"])
        require(app.staticTexts["Work (primary)"])
        require(app.staticTexts["Work (secondary)"])
        require(app.staticTexts["Conflicting copies or previously deleted accounts were skipped."])
        XCTAssertFalse(app.switches[A11y.importUpdate].firstMatch.exists)
        scrollAndTap(app.buttons[A11y.importConfirm], in: app)
        tap(app.alerts["Imported"].buttons["OK"])
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
        XCTAssertEqual(app.buttons[A11y.code("Archive", "anna")].value as? String, "2 8 7 0 8 2")
        for name in ["primary", "secondary"] {
            XCTAssertFalse(app.otherElements[A11y.row("Work", name)].exists)
        }
    }

    func testAddSheetImportBackAndClose() {
        let app = openVault()
        selectAddMethod(A11y.addSheetImport, in: app)
        require(app.secureTextFields[A11y.importPassword])
        require(app.buttons[A11y.importSubmit])
        goBack(app)
        tap(app.buttons["Close"])
        require(id(A11y.listEmpty, in: app))
    }

    func testBiometricRetryUnlocksOnlyTheRequestedSecret() {
        let other = SeedAccount(name: "bob", issuer: "Beta", secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")
        let app = launchApp(seedPassword: password, accounts: [sample, other], biometrics: .retryReveal)
        require(app.buttons[A11y.listAdd].firstMatch, timeout: 12)
        details(sample, in: app)
        scrollAndTap(app.buttons[A11y.detailRevealSecret], in: app)
        let retry = app.buttons[A11y.authBiometric]
        require(retry)
        XCTAssertFalse(app.staticTexts[sample.secret].exists)
        scrollAndTap(retry, in: app)
        require(app.staticTexts[sample.secret])
        XCTAssertFalse(app.staticTexts[other.secret].exists)
        tap(app.buttons[A11y.transferClose])
        require(app.buttons[A11y.detailRevealSecret])
        XCTAssertFalse(app.staticTexts[sample.secret].exists)
    }

    func testFailedBiometricsOnSecretRevealAllowsRetryOrPassword() {
        let app = launchApp(seedPassword: password, accounts: [sample], biometrics: .failure)
        tap(app.buttons[A11y.loginSwitchToPassword])
        enterPassword(password, in: app)
        details(sample, in: app)
        scrollAndTap(app.buttons[A11y.detailRevealSecret], in: app)
        let retry = app.buttons[A11y.authBiometric]
        scrollAndTap(retry, in: app)
        require(app.secureTextFields[A11y.authPassword])
        XCTAssertFalse(app.staticTexts[sample.secret].exists)
        XCTAssertFalse(app.buttons[A11y.transferCopySecret].exists)
        typeSecure(password, into: app.secureTextFields[A11y.authPassword])
        scrollAndTap(app.buttons[A11y.authUnlock], in: app)
        require(app.staticTexts[sample.secret], timeout: 12)
        tap(app.buttons[A11y.transferClose])
        require(app.buttons[A11y.detailRevealSecret])
        XCTAssertFalse(app.staticTexts[sample.secret].exists)
    }

    func testReauthErrorCancelAndRetryDoesNotExposeKey() {
        let app = launchApp(seedPassword: password, accounts: [sample])
        enterPassword(password, in: app)
        details(sample, in: app)
        let reveal = app.buttons[A11y.detailRevealSecret]
        scrollAndTap(reveal, in: app)
        let field = app.secureTextFields[A11y.authPassword]
        let unlock = app.buttons[A11y.authUnlock]
        require(field)
        XCTAssertFalse(unlock.isEnabled)
        typeSecure("wrong", into: field)
        scrollAndTap(unlock, in: app)
        require(app.staticTexts["Password is incorrect"])
        XCTAssertFalse(unlock.isEnabled)
        XCTAssertFalse(app.staticTexts[sample.secret].exists)
        XCTAssertFalse(app.buttons[A11y.transferCopySecret].exists)
        tap(app.buttons[A11y.authClose])
        scrollAndTap(reveal, in: app)
        require(field)
        XCTAssertFalse(unlock.isEnabled)
        typeSecure(password, into: field)
        scrollAndTap(unlock, in: app)
        require(app.buttons[A11y.transferClose], timeout: 12)
        require(app.staticTexts[sample.secret])
        scrollAndTap(app.buttons[A11y.transferCopySecret], in: app)
        leaveAndReturn(app)
        require(app.buttons[A11y.listPreferences].firstMatch, timeout: 12)
        XCTAssertFalse(app.staticTexts[sample.secret].exists)
        XCTAssertFalse(app.buttons[A11y.transferCopySecret].exists)
    }

    func testRenderedTransferQRIncludesTheAdvancedCounterAndRestoresIt() async throws {
        let account = SeedAccount(name: "anna", issuer: "Acme", secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", type: "hotp")
        let app = openVault([account])
        tap(app.buttons[A11y.advanceHOTP])
        XCTAssertEqual(app.buttons[A11y.code("Acme", "anna")].value as? String, "2 8 7 0 8 2")
        details(account, in: app)
        scrollAndTap(app.buttons[A11y.detailRevealSecret], in: app)
        let qr = id(A11y.transferQR, in: app)
        require(qr)
        // Accessibility can expose the QR before the presentation has finished.
        var symbols: [String] = []
        let readable = try await waitUntil(timeout: .seconds(6)) {
            guard app.frame.contains(qr.frame) else { return false }
            symbols = try qrPayloads(in: qr)
            return symbols.count == 1
        }
        XCTAssertTrue(readable, "The rendered transfer code must decode to one QR payload")
        let uri = try XCTUnwrap(symbols.first)
        let parts = try XCTUnwrap(URLComponents(string: uri))
        XCTAssertEqual(parts.scheme, "otpauth")
        XCTAssertEqual(parts.host, "hotp")
        XCTAssertEqual(parts.path, "/Acme:anna")
        XCTAssertEqual(parts.queryItems?.first(where: { $0.name == "counter" })?.value, "1")
        XCTAssertEqual(parts.queryItems?.first(where: { $0.name == "secret" })?.value, account.secret)
        tap(app.buttons[A11y.transferClose])
        app.terminate()

        let receiver = openVault(clipboard: uri)
        selectAddMethod(A11y.addSheetClipboard, in: receiver)
        scrollAndTap(receiver.buttons[A11y.addSave], in: receiver)
        let restored = receiver.buttons[A11y.code("Acme", "anna")]
        require(restored)
        XCTAssertEqual(restored.value as? String, "2 8 7 0 8 2")
    }

    func testTransferExpiresAndRequiresFreshAuthorization() {
        let app = openVault([sample])
        details(sample, in: app)
        let reveal = app.buttons[A11y.detailRevealSecret]
        scrollAndTap(reveal, in: app)
        let close = app.buttons[A11y.transferClose]
        require(close)
        let timer = id(A11y.transferTimer, in: app)
        require(timer)
        require(app.staticTexts[sample.secret])
        let start = ProcessInfo.processInfo.systemUptime
        let initial = timer.label
        XCTAssertTrue(initial.hasPrefix("Hides in 0:"))
        let countdown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", initial), object: timer)
        XCTAssertEqual(XCTWaiter.wait(for: [countdown], timeout: 4), .completed)
        XCTAssertTrue(timer.label.hasPrefix("Hides in 0:"))
        XCTAssertTrue(close.waitForNonExistence(timeout: 50))
        XCTAssertGreaterThan(ProcessInfo.processInfo.systemUptime - start, 37)
        // The navigation bar disappears before the sheet content on iOS 26.
        XCTAssertTrue(app.staticTexts[sample.secret].waitForNonExistence(timeout: 3))
        XCTAssertTrue(timer.waitForNonExistence(timeout: 3))
        XCTAssertFalse(id(A11y.transferQR, in: app).exists)
        require(reveal)
        scrollAndTap(reveal, in: app)
        require(close)
        tap(close)
        require(reveal)
    }
}
#endif
