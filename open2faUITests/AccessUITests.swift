#if !targetEnvironment(macCatalyst)
import XCTest

@MainActor
final class AccessUITests: VaultUITestCase {
    private func checkLoadingState(_ app: XCUIApplication, label: String = "Opening vault…",
                                   file: StaticString = #filePath, line: UInt = #line) throws {
        let progress = app.descendants(matching: .any).matching(identifier: A11y.listLoading).firstMatch
        require(progress, timeout: 15, file: file, line: line)
        XCTAssertGreaterThan(progress.frame.height, 0, file: file, line: line)
        let screen = try app.snapshot()
        let spinner = try XCTUnwrap(find(A11y.listLoading, in: screen), file: file, line: line)
        // iOS may prepend its localized "In progress" announcement to the app's own label.
        let systemPrefix = spinner.elementType == .activityIndicator && spinner.label.hasSuffix(", " + label)
        XCTAssertTrue(spinner.label == label || systemPrefix,
                      "Expected \(label), got \(spinner.label)", file: file, line: line)
        let hidden = [A11y.listEmpty, A11y.listEmptyAdd, A11y.listAdd, A11y.listBackup, A11y.row(sample.issuer, sample.name)]
        for identifier in hidden {
            XCTAssertNil(find(identifier, in: screen), "Exposed \(identifier) before first read", file: file, line: line)
        }
    }

    func testPopulatedVaultIsNeverPresentedAsEmptyDuringSlowReads() throws {
        let app = launchApp(seedPassword: password, accounts: [sample], biometrics: .success,
                            lockTimeout: 60, slowAccountReads: true)
        let row = app.otherElements[A11y.row(sample.issuer, sample.name)]
        try checkLoadingState(app)
        capture("Reading-Accounts")
        require(row, timeout: 12)
        XCTAssertFalse(id(A11y.listLoading, in: app).exists)
        leaveAndReturn(app)
        try checkLoadingState(app)
        require(row, timeout: 12)
        XCTAssertFalse(id(A11y.listEmpty, in: app).exists)
    }

    func testEmptyVaultOffersAddingOnlyAfterTheReadCompletes() throws {
        let app = launchApp(seedPassword: password, biometrics: .success, language: "ru",
                            textSize: .accessibilityExtraExtraExtraLarge, slowAccountReads: true)
        try checkLoadingState(app, label: "Открываем хранилище…")
        capture("Reading-Empty-Vault-RU")
        let title = id(A11y.listEmpty, in: app)
        require(title, timeout: 12)
        let dockAdd = app.buttons[A11y.listAdd].firstMatch
        require(dockAdd)
        XCTAssertFalse(id(A11y.listLoading, in: app).exists)
        let action = app.buttons[A11y.listEmptyAdd]
        let search = id(A11y.dockSearch, in: app)
        require(action)
        require(search)
        capture("Empty-Vault-AX")
        XCTAssertTrue(action.label.contains("Добавить аккаунт"))
        XCTAssertLessThanOrEqual(action.frame.maxY, min(search.frame.minY, dockAdd.frame.minY))
        XCTAssertEqual(title.label, "Пока нет аккаунтов")
        XCTAssertLessThanOrEqual(title.frame.maxY, action.frame.minY)
        // The two words fit on separate lines at the same scale as the heading.
        XCTAssertLessThanOrEqual(action.frame.height, title.frame.height + 20)
        XCTAssertTrue(action.isHittable && dockAdd.isHittable)
        tap(action)
        require(app.buttons[A11y.addSheetManual])
    }

    func testBackgroundLockDuringFirstReadRequiresAFreshUnlock() throws {
        let app = launchApp(seedPassword: password, accounts: [sample], lockTimeout: 0, slowAccountReads: true)
        enterPassword(password, in: app)
        try checkLoadingState(app)
        leaveAndReturn(app)
        require(app.secureTextFields[A11y.loginPassword])
        XCTAssertFalse(id(A11y.listLoading, in: app).exists)
        XCTAssertFalse(app.buttons[A11y.listAdd].firstMatch.exists)
        enterPassword(password, in: app)
        try checkLoadingState(app)
        require(app.buttons[A11y.code(sample.issuer, sample.name)], timeout: 12)
    }

    func testUnreadableLegacyRecordDoesNotBlockReadableAccounts() {
        let app = launchApp(seedPassword: password, accounts: [sample], broken: 1, legacyVault: true)
        require(app.staticTexts["Enter your password once to upgrade encryption"], timeout: 12)
        enterPassword(password, in: app)
        require(app.buttons[A11y.code(sample.issuer, sample.name)], timeout: 15)
        require(id(A11y.listUndecryptable, in: app))
        capture("Migration-Unreadable-Record")
    }

    func testOfflineLegacyUpgradeOffersToContinueWithoutSync() {
        let app = launchApp(seedPassword: password, accounts: [sample], cloud: .offline,
                            defaults: ["cloudSync": true], legacyVault: true)
        require(app.secureTextFields[A11y.loginPassword], timeout: 12)
        enterPassword(password, in: app)
        let alert = app.alerts["iCloud"]
        require(alert, timeout: 15)
        capture("Migration-Offline")
        XCTAssertFalse(app.buttons[A11y.listAdd].firstMatch.exists)
        tap(alert.buttons["Continue without sync"])
        require(app.buttons[A11y.code(sample.issuer, sample.name)], timeout: 15)
    }

    func testLegacyUpgradeAcceptsPasswordChangedOnAnotherDevice() {
        let app = launchApp(seedPassword: password, accounts: [sample], cloud: .passwordConflict,
                            defaults: ["cloudSync": true], legacyVault: true)
        require(app.secureTextFields[A11y.loginPassword], timeout: 12)
        enterPassword(password, in: app)
        let alert = app.alerts["iCloud"]
        require(alert, timeout: 15)
        capture("Migration-Password-Changed")
        tap(alert.buttons["Enter new password"])
        require(app.staticTexts["Enter the new password from your other device"])
        enterPassword("changed on another device", in: app)
        require(app.buttons[A11y.code(sample.issuer, sample.name)], timeout: 15)
    }

    func testScreenCaptureOnReturnCoversUnlockedVaultAndHidesAccessibleCodes() {
        let app = launchApp(seedPassword: password, accounts: [sample], biometrics: .success,
                            lockTimeout: 600, captureOnReturn: true)
        let code = app.buttons[A11y.code(sample.issuer, sample.name)]
        let add = app.buttons[A11y.listAdd].firstMatch
        require(code, timeout: 12)
        require(add)
        let screen = app.frame
        leaveAndReturn(app)
        let cover = app.descendants(matching: .any)[A11y.privacyCover].firstMatch
        require(cover)
        // runningForeground can arrive during the Home Screen's zoom animation.
        let fullScreen = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            cover.frame.contains(screen.insetBy(dx: 1, dy: 1))
        }, object: nil)
        let result = XCTWaiter.wait(for: [fullScreen], timeout: 6)
        capture("Privacy-Captured")
        XCTAssertEqual(result, .completed, "Shield \(cover.frame) must cover \(screen)")
        XCTAssertFalse(code.exists)
        XCTAssertFalse(add.exists)
        XCTAssertFalse(app.staticTexts[sample.name].exists)
        XCTAssertFalse(app.staticTexts[sample.issuer].exists)
    }

    func testRecoveryDoesNotOfferToOverwriteAnExistingVault() {
        let app = launchApp(defaults: ["alreadyInited": true])
        require(id(A11y.loginRecovery, in: app))
        XCTAssertTrue(id(A11y.loginRecovery, in: app).frame.contains(app.buttons["Retry"].frame))
        tap(app.buttons["Retry"])
        require(app.staticTexts["Vault needs recovery"])
        XCTAssertFalse(app.buttons[A11y.onboardingCreate].exists)
        XCTAssertFalse(app.buttons[A11y.listAdd].exists)
    }

    func testPasswordVisibilityAndFailedLoginClearTheField() {
        let app = launchApp(seedPassword: password)
        let secure = app.secureTextFields[A11y.loginPassword]
        require(secure)
        let submit = app.buttons[A11y.loginSubmit]
        XCTAssertFalse(submit.isEnabled)
        typeSecure("incorrect", into: secure)
        tap(app.buttons["Show password"])
        let visible = app.textFields[A11y.loginPassword]
        require(visible)
        XCTAssertEqual(visible.value as? String, "incorrect")
        tap(app.buttons["Hide password"])
        require(secure)
        tap(submit)
        require(id(A11y.loginInlineError, in: app))
        XCTAssertEqual(id(A11y.loginInlineError, in: app).label, "Password is incorrect")
        XCTAssertFalse(submit.isEnabled)
        XCTAssertFalse(visible.exists)
        XCTAssertFalse(app.buttons[A11y.listAdd].exists)
        enterPassword(password, in: app)
        require(app.buttons[A11y.listAdd].firstMatch)
    }

    func testBiometryRetryAndReturnToPassword() {
        let app = launchApp(seedPassword: password, biometrics: .failure)
        let usePassword = app.buttons[A11y.loginSwitchToPassword]
        require(usePassword, timeout: 12)
        tap(app.buttons[A11y.loginBiometricRetry])
        tap(usePassword)
        require(app.secureTextFields[A11y.loginPassword])
        tap(app.buttons[A11y.loginBiometricRetry])
        tap(usePassword)
        XCTAssertFalse(app.buttons[A11y.listAdd].exists)
        enterPassword(password, in: app)
        require(app.buttons[A11y.listAdd].firstMatch)
    }

    func testTouchIDRetryFromPasswordModeUnlocksTheExpectedVault() {
        let app = launchApp(seedPassword: password, accounts: [sample], biometrics: .retryTouchID)
        let retry = app.buttons[A11y.loginBiometricRetry]
        require(retry, timeout: 12)
        XCTAssertTrue(retry.label.contains("Unlock with Touch ID"))
        let code = app.buttons[A11y.code(sample.issuer, sample.name)]
        XCTAssertFalse(code.exists)
        tap(app.buttons[A11y.loginSwitchToPassword])
        require(app.secureTextFields[A11y.loginPassword])
        XCTAssertTrue(retry.label.contains("Use Touch ID"))
        XCTAssertFalse(code.exists)
        tap(retry)
        require(code, timeout: 12)
        XCTAssertFalse(retry.exists)
        XCTAssertFalse(app.secureTextFields[A11y.loginPassword].exists)
    }

    func testMissingBiometricKeyOffersPasswordAndPreservesVault() {
        // XCTest types through the active keyboard layout in this localized test.
        let passcode = "620935104827"
        let app = launchApp(seedPassword: passcode, accounts: [sample], biometrics: .missingKey, language: "ru")
        require(app.alerts.firstMatch.staticTexts["Введите пароль, чтобы снова включить вход по биометрии."], timeout: 12)
        XCTAssertFalse(app.buttons[A11y.listAdd].exists)
        dismissAlert(button: "Повторить", in: app)
        enterPassword(passcode, in: app)
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
    }

    func testBiometricSettingRollsBackWhenKeychainCannotRemoveKey() {
        let app = launchApp(seedPassword: password, accounts: [sample], biometrics: .removalFailure)
        settings(app)
        checkSwitch(A11y.prefsBiometric, true, in: app)
        tapSwitch(A11y.prefsBiometric, in: app)
        let error = app.staticTexts[A11y.prefsBiometricError]
        require(error)
        XCTAssertFalse(error.label.isEmpty)
        checkSwitch(A11y.prefsBiometric, true, in: app)
        goBack(app)
        settings(app)
        checkSwitch(A11y.prefsBiometric, true, in: app)
    }

    func testOnboardingBackPreservesPasswordAndExplicitOptOut() {
        let app = launchApp(biometrics: .success, cloud: .empty)
        tap(app.buttons[A11y.onboardingCreate])
        tap(app.buttons["Back"])
        tap(app.buttons[A11y.onboardingCreate])
        typeSecure(password, into: app.secureTextFields[A11y.loginPassword])
        typeSecure(password, into: app.secureTextFields[A11y.loginConfirm])
        let next = app.buttons[A11y.onboardingContinue]
        scrollAndTap(next, in: app)
        tapSwitch(A11y.loginBiometricToggle, in: app)
        tapSwitch(A11y.loginCloudToggle, in: app)
        tap(app.buttons["Back"])
        require(app.secureTextFields[A11y.loginConfirm])
        XCTAssertTrue(next.isEnabled)
        scrollAndTap(next, in: app)
        checkSwitch(A11y.loginBiometricToggle, false, in: app)
        checkSwitch(A11y.loginCloudToggle, false, in: app)
        tap(app.buttons[A11y.loginSubmit])
        require(app.buttons[A11y.listPreferences], timeout: 15)
        settings(app)
        checkSwitch(A11y.prefsBiometric, false, in: app)
        checkSwitch(A11y.prefsSync, false, in: app)
    }

    func testChangePasswordThenRelockRejectsOldPasswordAndRetainsAccounts() {
        let app = launchApp(seedPassword: password, accounts: [sample], lockTimeout: 0)
        enterPassword(password, in: app)
        settings(app)
        XCTAssertFalse(app.switches[A11y.prefsBiometric].firstMatch.isEnabled)
        tap(app.buttons[A11y.prefsChange])
        let submit = app.buttons[A11y.changeSubmit]
        let replacement = "new master key 29"
        typeSecure(password, into: app.secureTextFields[A11y.changeCurrent])
        typeSecure(replacement, into: app.secureTextFields[A11y.changeNew])
        let confirm = app.secureTextFields[A11y.changeConfirm]
        typeSecure("oops", into: confirm)
        XCTAssertFalse(submit.isEnabled)
        deleteText(in: confirm, count: 4)
        typeSecure(replacement, into: confirm)
        scrollAndTap(submit, in: app)
        require(app.buttons[A11y.prefsChange], timeout: 15)
        goBack(app)
        let row = app.otherElements[A11y.row(sample.issuer, sample.name)]
        require(row)
        leaveAndReturn(app)
        require(app.secureTextFields[A11y.loginPassword])
        XCTAssertFalse(row.exists)
        enterPassword(password, in: app)
        require(id(A11y.loginInlineError, in: app))
        enterPassword(replacement, in: app)
        require(row, timeout: 15)
    }

    func testTimeoutSelectionAndBiometricSwitchPersistAcrossNavigation() {
        let app = openVault([sample])
        settings(app)
        tapSwitch(A11y.prefsBiometric, in: app)
        checkSwitch(A11y.prefsBiometric, false, in: app)
        tap(app.buttons[A11y.prefsTimeout])
        let previous = app.buttons[A11y.timeout(60)]
        require(previous)
        XCTAssertTrue(previous.isSelected)
        for seconds in [15, 30, 60, 120, 180, 300, 600] {
            let item = app.buttons[A11y.timeout(seconds)]
            scrollAndTap(item, in: app)
            XCTAssertTrue(item.isSelected)
            XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'timeout.' AND selected == true")).count, 1)
        }
        goBack(app)
        goBack(app)
        settings(app)
        checkSwitch(A11y.prefsBiometric, false, in: app)
        tapSwitch(A11y.prefsBiometric, in: app)
        checkSwitch(A11y.prefsBiometric, true, in: app)
        tap(app.buttons[A11y.prefsTimeout])
        require(app.buttons[A11y.timeout(600)])
        XCTAssertTrue(app.buttons[A11y.timeout(600)].isSelected)
    }

    func testBackupReminderOpensSettingsAndDismissPersists() {
        let app = openVault([sample])
        let reminder = app.buttons[A11y.listBackup]
        tap(reminder)
        require(app.buttons[A11y.prefsExport])
        goBack(app)
        tap(app.buttons[A11y.listBackupDismiss])
        XCTAssertTrue(reminder.waitForNonExistence(timeout: 4))
        settings(app)
        goBack(app)
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
        XCTAssertFalse(reminder.exists)
    }

    func testIncompleteVaultExplainsWhyBackupIsUnavailableBeforeAskingForPassword() {
        let app = launchApp(seedPassword: password, accounts: [sample], biometrics: .success, broken: 1)
        require(app.staticTexts[A11y.listUndecryptable], timeout: 12)
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
        XCTAssertFalse(app.buttons[A11y.listBackup].exists)
        settings(app)
        scrollAndTap(app.buttons[A11y.prefsExport], in: app)
        require(app.staticTexts[A11y.exportUnavailable])
        XCTAssertTrue(app.staticTexts[A11y.exportUnavailable].label.contains("Recover them before creating a backup"))
        XCTAssertFalse(app.secureTextFields[A11y.exportPassword].exists)
        XCTAssertFalse(app.buttons[A11y.exportSubmit].exists)
        goBack(app)
        goBack(app)
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
    }

    func testAboutHasVersionPrivacyAndCredits() throws {
        let app = openVault()
        settings(app)
        scrollAndTap(app.buttons[A11y.prefsCredits], in: app)
        require(app.staticTexts["Privacy by default"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Version '")).firstMatch.exists)
        for title in ["GitHub", "Privacy Policy", "Contact", "CryptoSwift", "RealmSwift"] {
            let link = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
            scrollTo(link, in: app)
            XCTAssertTrue(link.isHittable, title)
        }
        capture("About-Credits")
        goBack(app)
        require(app.buttons[A11y.prefsCredits])
    }
}
#endif
