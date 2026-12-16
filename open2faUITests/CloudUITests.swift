#if !targetEnvironment(macCatalyst)
import XCTest

/// All remote records, including the ones deleted or overwritten here, belong to
/// the in-memory gateway created for this one launch.
@MainActor
final class CloudUITests: VaultUITestCase {
    func testLandscapeCloudRestoreKeepsThePasswordAndUnlockActionReachable() {
        let app = launchApp(cloud: .sameVault)
        require(app.buttons[A11y.cloudRestore], timeout: 12)
        rotateForTest(.landscapeRight)
        scrollAndTap(app.buttons[A11y.cloudRestore], in: app)
        enterPassword(password, in: app)
        require(app.buttons[A11y.listAdd].firstMatch, timeout: 15)
        XCUIDevice.shared.orientation = .portrait
        settings(app)
        checkSwitch(A11y.prefsSync, true, in: app)
    }

    func testOrphanedCloudAccountsCannotBeRestoredAsAnEmptyVault() {
        let app = launchApp(cloud: .orphaned)
        let failure = "Open2FA cannot read the iCloud vault header."
        require(app.buttons[A11y.cloudRestore], timeout: 12)
        scrollAndTap(app.buttons[A11y.cloudRestore], in: app)
        require(app.alerts.firstMatch.staticTexts[failure])
        capture("Cloud-Unreadable-Header")
        XCTAssertFalse(app.secureTextFields[A11y.loginPassword].exists)
        XCTAssertFalse(app.buttons[A11y.listAdd].firstMatch.exists)
        tap(app.alerts["iCloud"].buttons["OK"])
        scrollAndTap(app.buttons[A11y.cloudDisable], in: app)
        tap(app.buttons[A11y.onboardingRestore])
        tap(app.buttons[A11y.onboardingRestoreCloud])
        require(app.alerts["iCloud"].staticTexts[failure])
        tap(app.alerts["iCloud"].buttons["Cancel"])
        require(app.buttons[A11y.onboardingCreate])
    }

    func testInterruptedCloudDeleteDuringSetupCanBeRetried() {
        let app = launchApp(cloud: .sameVault, interruptCloudChange: true)
        let delete = app.buttons[A11y.cloudDelete]
        require(delete, timeout: 12)
        scrollAndTap(delete, in: app)
        dismissAlert(button: "Delete", in: app)
        require(app.alerts.firstMatch.staticTexts["iCloud is unreachable. Connect to the internet to continue."])
        XCTAssertFalse(app.buttons[A11y.listAdd].firstMatch.exists)
        capture("Cloud-Delete-Interrupted")
        tap(app.alerts["iCloud"].buttons["OK"])
        scrollAndTap(delete, in: app)
        dismissAlert(button: "Delete", in: app)
        tap(app.buttons[A11y.onboardingRestore])
        tap(app.buttons[A11y.onboardingRestoreCloud])
        require(app.alerts["iCloud"].staticTexts["No Open2FA vault was found in iCloud."])
    }

    func testCloudChangeDuringRestoreRejectsStalePreviewAndAcceptsFreshPassword() {
        let app = launchApp(cloud: .changedAfterPreview)
        require(app.buttons[A11y.cloudRestore], timeout: 12)
        scrollAndTap(app.buttons[A11y.cloudRestore], in: app)
        enterPassword("older vault password", in: app)
        require(app.alerts["iCloud"].staticTexts["The iCloud vault changed. Choose Restore again to load the latest version."])
        XCTAssertFalse(app.buttons[A11y.listAdd].firstMatch.exists)
        dismissAlert(button: "OK", in: app)
        tap(app.buttons[A11y.onboardingRestore])
        tap(app.buttons[A11y.onboardingRestoreCloud])
        require(app.secureTextFields[A11y.loginPassword])
        XCTAssertFalse(app.buttons[A11y.loginSubmit].isEnabled)
        enterPassword(password, in: app)
        require(app.buttons[A11y.listAdd].firstMatch, timeout: 15)
    }

    func testManualRestoreDistinguishesSignedOutOfflineAndEmpty() {
        let cases: [(CloudMode, String)] = [
            (.off, "Sign in to iCloud on this device and try again."),
            (.offline, "iCloud is unreachable. Connect to the internet to continue."),
            (.empty, "No Open2FA vault was found in iCloud.")
        ]
        for (mode, message) in cases {
            let app = launchApp(cloud: mode)
            tap(app.buttons[A11y.onboardingRestore])
            tap(app.buttons[A11y.onboardingRestoreCloud])
            let alert = app.alerts["iCloud"]
            require(alert.staticTexts[message])
            tap(alert.buttons["Retry"])
            require(alert.staticTexts[message])
            tap(alert.buttons["Cancel"])
            require(app.buttons[A11y.onboardingCreate])
            XCTAssertFalse(app.buttons[A11y.loginSubmit].exists)
            app.terminate()
        }
    }

    func testRetryAfterGoingOnlineOpensTheRestoredVault() {
        let app = launchApp(cloud: .reconnectOnRetry)
        tap(app.buttons[A11y.onboardingRestore])
        tap(app.buttons[A11y.onboardingRestoreCloud])
        let offline = app.alerts["iCloud"]
        require(offline.staticTexts["iCloud is unreachable. Connect to the internet to continue."])
        tap(offline.buttons["Retry"])
        require(app.secureTextFields[A11y.loginPassword])
        XCTAssertFalse(offline.exists)
        enterPassword(password, in: app)
        require(app.buttons[A11y.listAdd].firstMatch, timeout: 15)
    }

    func testCloudRestoreHonorsBiometricOptOut() {
        let app = launchApp(biometrics: .success, cloud: .sameVault)
        let restore = app.buttons[A11y.cloudRestore]
        require(restore, timeout: 12)
        scrollAndTap(restore, in: app)
        let toggle = app.switches[A11y.loginBiometricToggle].firstMatch
        require(toggle)
        scrollTo(toggle, in: app)
        checkSwitch(A11y.loginBiometricToggle, true, in: app)
        tapSwitch(A11y.loginBiometricToggle, in: app)
        checkSwitch(A11y.loginBiometricToggle, false, in: app)
        enterPassword(password, in: app)
        require(app.buttons[A11y.listPreferences].firstMatch, timeout: 15)
        settings(app)
        checkSwitch(A11y.prefsBiometric, false, in: app)
        checkSwitch(A11y.prefsSync, true, in: app)
    }

    func testLegacyCloudVaultUpgradesOnlyAfterPasswordVerification() {
        let app = launchApp(cloud: .sameVault, lockTimeout: 0, legacyVault: true)
        require(app.buttons[A11y.cloudRestore], timeout: 12)
        scrollAndTap(app.buttons[A11y.cloudRestore], in: app)
        let upgrade = app.staticTexts["Enter your password once to upgrade encryption"]
        require(upgrade)
        enterPassword("oops", in: app)
        require(id(A11y.loginInlineError, in: app))
        XCTAssertFalse(app.buttons[A11y.listAdd].firstMatch.exists)
        enterPassword(password, in: app)
        require(app.buttons[A11y.listPreferences].firstMatch, timeout: 15)
        settings(app)
        checkSwitch(A11y.prefsSync, true, in: app)
        goBack(app)
        leaveAndReturn(app)
        require(app.secureTextFields[A11y.loginPassword])
        XCTAssertFalse(upgrade.exists)
        enterPassword(password, in: app)
        require(app.buttons[A11y.listAdd].firstMatch, timeout: 15)
    }

    func testCloudRestoreWrongPasswordCancelAndChooseAgain() {
        let app = launchApp(cloud: .sameVault)
        let restore = app.buttons[A11y.cloudRestore]
        require(restore, timeout: 12)
        scrollAndTap(restore, in: app)
        enterPassword("oops", in: app)
        require(id(A11y.loginInlineError, in: app))
        scrollAndTap(app.buttons["Choose another restore method"], in: app)
        tap(app.buttons[A11y.onboardingRestore])
        tap(app.buttons[A11y.onboardingRestoreCloud])
        require(app.secureTextFields[A11y.loginPassword])
        XCTAssertFalse(id(A11y.loginInlineError, in: app).exists)
        XCTAssertFalse(app.buttons[A11y.loginSubmit].isEnabled)
        enterPassword(password, in: app)
        require(app.buttons[A11y.listPreferences].firstMatch, timeout: 15)
        settings(app)
        checkSwitch(A11y.prefsSync, true, in: app)
    }

    func testCloudDeleteCancellationAndDisableKeepRestoreAvailable() {
        let app = launchApp(cloud: .sameVault)
        let delete = app.buttons[A11y.cloudDelete]
        require(delete, timeout: 12)
        scrollAndTap(delete, in: app)
        dismissAlert(button: "Cancel", in: app)
        scrollAndTap(app.buttons[A11y.cloudDisable], in: app)
        tap(app.buttons[A11y.onboardingRestore])
        tap(app.buttons[A11y.onboardingRestoreCloud])
        require(app.staticTexts["Enter the iCloud vault password"])
    }

    func testCloudDeleteLeavesNoRemoteVaultToRestore() {
        let app = launchApp(cloud: .sameVault)
        let delete = app.buttons[A11y.cloudDelete]
        require(delete, timeout: 12)
        scrollAndTap(delete, in: app)
        dismissAlert(button: "Delete", in: app)
        tap(app.buttons[A11y.onboardingRestore])
        tap(app.buttons[A11y.onboardingRestoreCloud])
        require(app.alerts["iCloud"].staticTexts["No Open2FA vault was found in iCloud."])
        dismissAlert(button: "Cancel", in: app)
        require(app.buttons[A11y.onboardingCreate])
    }

    func testMergeThenDisablePreservesLocalAccounts() {
        let app = openVault([sample], cloud: .sameVault)
        settings(app)
        checkSwitch(A11y.prefsSync, false, in: app)
        tapSwitch(A11y.prefsSync, in: app)
        dismissAlert(button: "Merge with iCloud", in: app)
        checkSwitch(A11y.prefsSync, true, in: app)
        require(app.staticTexts[A11y.prefsSyncStatus])
        tapSwitch(A11y.prefsSync, in: app)
        checkSwitch(A11y.prefsSync, false, in: app)
        goBack(app)
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
    }

    private func submitSyncedPasswordChange(to replacement: String, in app: XCUIApplication) {
        enterPassword(password, in: app)
        settings(app)
        tapSwitch(A11y.prefsSync, in: app)
        dismissAlert(button: "Merge with iCloud", in: app)
        checkSwitch(A11y.prefsSync, true, in: app)
        tap(app.buttons[A11y.prefsChange])
        typeSecure(password, into: app.secureTextFields[A11y.changeCurrent])
        typeSecure(replacement, into: app.secureTextFields[A11y.changeNew])
        typeSecure(replacement, into: app.secureTextFields[A11y.changeConfirm])
        scrollAndTap(app.buttons[A11y.changeSubmit], in: app)
    }

    func testConflictingCloudRevisionRejectsTheProposedPassword() {
        let replacement = "new master key 29"
        let app = launchApp(seedPassword: password, accounts: [sample], cloud: .passwordConflict, lockTimeout: 0)
        submitSyncedPasswordChange(to: replacement, in: app)
        let message = "Another device changed the password first. Try again."
        require(app.alerts["Error"].staticTexts[message], timeout: 12)
        dismissAlert(button: "OK", in: app)
        XCTAssertTrue(app.alerts["Error"].waitForNonExistence(timeout: 4))
        leaveAndReturn(app)
        require(app.secureTextFields[A11y.loginPassword])
        let row = app.otherElements[A11y.row(sample.issuer, sample.name)]
        enterPassword(replacement, in: app)
        require(id(A11y.loginInlineError, in: app))
        XCTAssertFalse(row.exists)
        enterPassword(password, in: app)
        require(row, timeout: 15)
    }

    func testLostPasswordChangeReplyRecoversOnNextUnlock() {
        let replacement = "new master key 29"
        let app = launchApp(seedPassword: password, accounts: [sample], cloud: .sameVault, lockTimeout: 0,
                            interruptCloudChange: true)
        submitSyncedPasswordChange(to: replacement, in: app)
        let message = "The password change is pending. Reopen Open2FA while connected to iCloud and enter the new password."
        require(app.alerts["Error"].staticTexts[message], timeout: 12)
        dismissAlert(button: "OK", in: app)
        XCTAssertTrue(app.alerts["Error"].waitForNonExistence(timeout: 4))
        leaveAndReturn(app)
        require(app.secureTextFields[A11y.loginPassword])
        XCTAssertFalse(app.secureTextFields[A11y.changeNew].exists)
        let row = app.otherElements[A11y.row(sample.issuer, sample.name)]
        enterPassword(replacement, in: app)
        require(row, timeout: 15)
        let timer = id(A11y.liveCyclePill, in: app)
        require(timer)
        let gear = app.buttons[A11y.listPreferences].frame
        let add = app.buttons[A11y.listAdd].frame
        capture("Cloud-Recovered-Toolbar")
        XCTAssertLessThanOrEqual(timer.frame.maxX, gear.minX)
        XCTAssertEqual(gear.maxX, add.maxX, accuracy: 1)
        XCTAssertGreaterThanOrEqual(gear.width, 44)
        settings(app)
        checkSwitch(A11y.prefsSync, true, in: app)
        leaveAndReturn(app)
        enterPassword(password, in: app)
        require(id(A11y.loginInlineError, in: app))
        XCTAssertFalse(row.exists)
        enterPassword(replacement, in: app)
        require(row, timeout: 15)
    }

    func testForeignVaultReplaceThenDeleteRequiresSeparateConfirmations() {
        let app = openVault([sample], cloud: .foreignVault)
        settings(app)
        let replace = "Replace data in iCloud"
        tapSwitch(A11y.prefsSync, in: app)
        dismissAlert(button: "Restore from iCloud", in: app)
        dismissAlert(button: "OK", in: app)
        checkSwitch(A11y.prefsSync, false, in: app)
        tapSwitch(A11y.prefsSync, in: app)
        dismissAlert(button: replace, in: app)
        require(app.alerts["Replace data in iCloud?"])
        dismissAlert(button: "Cancel", in: app)
        checkSwitch(A11y.prefsSync, false, in: app)
        tapSwitch(A11y.prefsSync, in: app)
        dismissAlert(button: replace, in: app)
        require(app.alerts["Replace data in iCloud?"])
        dismissAlert(button: replace, in: app)
        checkSwitch(A11y.prefsSync, true, in: app)
        let delete = app.buttons[A11y.prefsDeleteCloud]
        scrollAndTap(delete, in: app)
        dismissAlert(button: "Cancel", in: app)
        checkSwitch(A11y.prefsSync, true, in: app)
        tap(delete)
        dismissAlert(button: "Delete from iCloud", in: app)
        checkSwitch(A11y.prefsSync, false, in: app)
        XCTAssertTrue(delete.waitForNonExistence(timeout: 5))
        goBack(app)
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
    }

    func testInterruptedCloudReplacementResumesWithoutLosingLocalData() {
        let app = launchApp(seedPassword: password, accounts: [sample], biometrics: .success,
                            cloud: .foreignVault, interruptCloudChange: true)
        require(app.buttons[A11y.listPreferences], timeout: 12)
        settings(app)
        tapSwitch(A11y.prefsSync, in: app)
        dismissAlert(button: "Replace data in iCloud", in: app)
        require(app.alerts["Replace data in iCloud?"])
        dismissAlert(button: "Replace data in iCloud", in: app)
        resumeChange(in: app, status: "iCloud replacement is unfinished.", syncEnabled: true)
    }

    func testInterruptedCloudDeletionResumesWithoutDeletingLocalData() {
        let app = launchApp(seedPassword: password, accounts: [sample], biometrics: .success,
                            cloud: .sameVault, interruptCloudChange: true)
        require(app.buttons[A11y.listPreferences], timeout: 12)
        settings(app)
        tapSwitch(A11y.prefsSync, in: app)
        dismissAlert(button: "Merge with iCloud", in: app)
        checkSwitch(A11y.prefsSync, true, in: app)
        scrollAndTap(app.buttons[A11y.prefsDeleteCloud], in: app)
        dismissAlert(button: "Delete from iCloud", in: app)
        resumeChange(in: app, status: "iCloud deletion is unfinished.", syncEnabled: false)
    }

    private func resumeChange(in app: XCUIApplication, status: String, syncEnabled: Bool) {
        require(app.alerts.firstMatch.staticTexts["iCloud is unreachable. Connect to the internet to continue."])
        dismissAlert(button: "OK", in: app)
        let resume = app.buttons["Continue pending operation"]
        require(resume)
        let changePassword = app.buttons[A11y.prefsChange]
        let explanation = app.staticTexts["Finish the iCloud operation before changing your password."]
        require(changePassword)
        XCTAssertFalse(changePassword.isEnabled)
        require(explanation)
        if syncEnabled { capture("Interrupted-Cloud-Replacement") }
        XCTAssertEqual(app.staticTexts[A11y.prefsSyncStatus].label, status)
        XCTAssertFalse(app.switches[A11y.prefsSync].firstMatch.exists)
        XCTAssertFalse(app.buttons[A11y.prefsDeleteCloud].exists)
        scrollAndTap(resume, in: app)
        XCTAssertTrue(resume.waitForNonExistence(timeout: 10))
        checkSwitch(A11y.prefsSync, syncEnabled, in: app)
        XCTAssertTrue(changePassword.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertFalse(explanation.exists)
        scrollAndTap(changePassword, in: app)
        require(app.secureTextFields[A11y.changeCurrent])
        goBack(app)
        goBack(app)
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
        XCTAssertEqual((app.buttons[A11y.code(sample.issuer, sample.name)].value as? String)?.filter(\.isNumber).count, 6)
    }

    func testOlderCloudVaultRequiresPasswordBeforeMerge() {
        let app = openVault([sample], cloud: .unsignedHeader)
        settings(app)
        let prompt = app.alerts["Enter the iCloud vault password"]
        func beginMerge() {
            tapSwitch(A11y.prefsSync, in: app)
            dismissAlert(button: "Merge with iCloud", in: app)
            require(prompt.secureTextFields.firstMatch)
        }
        beginMerge()
        tap(prompt.buttons["Cancel"])
        checkSwitch(A11y.prefsSync, false, in: app)
        beginMerge()
        typeSecure("wrong", into: prompt.secureTextFields.firstMatch)
        tap(prompt.buttons["Connect"])
        require(app.alerts["Error"])
        dismissAlert(button: "OK", in: app)
        checkSwitch(A11y.prefsSync, false, in: app)
        beginMerge()
        typeSecure(password, into: prompt.secureTextFields.firstMatch)
        tap(prompt.buttons["Connect"])
        checkSwitch(A11y.prefsSync, true, in: app)
        goBack(app)
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
    }

    func testBackgroundingDiscardsPendingCloudDeletionDecision() {
        let app = openVault([sample], cloud: .remoteDeletion)
        let review = app.buttons[A11y.cloudReview]
        tap(review)
        tap(app.buttons["Use iCloud copy"])
        let deletion = app.alerts["Delete on all devices?"]
        require(deletion)
        leaveAndReturn(app)
        require(review, timeout: 12)
        XCTAssertTrue(deletion.waitForNonExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Apply decision"].exists)
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
        tap(review)
        require(app.staticTexts["One copy was deleted."])
        XCTAssertFalse(deletion.exists)
        tap(app.buttons["Decide later"])
        require(review)
    }

    func testRemoteDeletionCanBeCancelledAndReplacedWithLocalCopy() {
        let app = openVault([sample], cloud: .remoteDeletion)
        tap(app.buttons[A11y.cloudReview])
        require(app.staticTexts["One copy was deleted."])
        tap(app.buttons["Use iCloud copy"])
        require(app.alerts["Delete on all devices?"])
        dismissAlert(button: "Cancel", in: app)
        tap(app.buttons["Keep on this device"])
        require(app.alerts["Restore on all devices?"])
        dismissAlert(button: "Apply decision", in: app)
        require(app.staticTexts["Nothing to review"])
        tap(app.buttons["Decide later"])
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
        XCTAssertFalse(app.buttons[A11y.cloudReview].exists)
    }

    func testRemoteDeletionRequiresConfirmationAndRemovesOnlyAffectedAccount() {
        let other = SeedAccount(name: "bob", issuer: "Beta", secret: sample.secret)
        let app = openVault([sample, other], cloud: .remoteDeletion)
        tap(app.buttons[A11y.cloudReview])
        tap(app.buttons["Use iCloud copy"])
        require(app.alerts["Delete on all devices?"])
        dismissAlert(button: "Apply decision", in: app)
        require(app.staticTexts["Nothing to review"])
        tap(app.buttons["Decide later"])
        require(app.otherElements[A11y.row(other.issuer, other.name)])
        XCTAssertFalse(app.otherElements[A11y.row(sample.issuer, sample.name)].exists)
        XCTAssertFalse(app.buttons[A11y.cloudReview].exists)
    }

    func testLastPostponedConflictRemainsReachableFromSettings() async throws {
        let app = openVault([sample], cloud: .damagedLocal)
        // Moving the only row between sections can publish the new button
        // before the old one has left the sheet. Wait for the row to settle
        // before asking XCTest to dismiss the sheet.
        func closeAfterMove(from oldTitle: String, to newTitle: String) async throws {
            let old = app.buttons[oldTitle]
            let new = app.buttons[newTitle]
            let close = app.buttons["Decide later"]
            var previous = CGRect.null
            let settled = try await waitUntil(timeout: .seconds(5)) {
                guard new.exists, !old.exists else { return false }
                let frame = new.frame
                defer { previous = frame }
                return !frame.isEmpty && frame == previous && new.isHittable && close.isHittable
            }
            XCTAssertTrue(settled, "Expected a stationary, usable \(newTitle) action")
            tap(close)
        }

        let banner = app.buttons[A11y.cloudReview]
        tap(banner)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", A11y.conflictDetailsPrefix)).firstMatch
        tap(row)
        scrollAndTap(app.buttons["Postpone on this device"], in: app)
        try await closeAfterMove(from: "Postpone on this device", to: "Review now")
        require(app.buttons[A11y.listPreferences].firstMatch)
        XCTAssertFalse(banner.exists)
        settings(app)
        let review = app.buttons[A11y.prefsConflicts]
        require(review)
        XCTAssertTrue(review.label.contains("Postponed iCloud conflicts"))
        scrollAndTap(review, in: app)
        tap(app.buttons["Review now"])
        try await closeAfterMove(from: "Review now", to: "Check again")
        goBack(app)
        require(banner)
        XCTAssertTrue(id(A11y.listUndecryptable, in: app).exists)
    }

    func testDamagedLocalAccountCanBeRepairedFromVerifiedCloudCopy() {
        let app = openVault([sample], cloud: .damagedLocal)
        tap(app.buttons[A11y.cloudReview])
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", A11y.conflictDetailsPrefix)).firstMatch
        tap(row)
        let repair = app.buttons["Restore from iCloud"]
        scrollAndTap(repair, in: app)
        require(app.alerts["Restore from iCloud?"])
        dismissAlert(button: "Cancel", in: app)
        tap(repair)
        dismissAlert(button: "Restore from iCloud", in: app)
        require(app.staticTexts["Nothing to review"])
        tap(app.buttons["Decide later"])
        require(app.otherElements[A11y.row(sample.issuer, "Server account")])
        XCTAssertFalse(app.buttons[A11y.cloudReview].exists)
        XCTAssertFalse(id(A11y.listUndecryptable, in: app).exists)
    }

    func testNewerUnreadableCloudCopyStopsAStaleRepair() {
        let app = openVault([sample], cloud: .staleRepair)
        let banner = app.buttons[A11y.cloudReview]
        tap(banner)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", A11y.conflictDetailsPrefix)).firstMatch
        tap(row)
        let repair = app.buttons["Restore from iCloud"]
        scrollAndTap(repair, in: app)
        require(app.alerts["Restore from iCloud?"])
        dismissAlert(button: "Restore from iCloud", in: app)
        require(app.staticTexts["Review the latest versions before choosing again."])
        require(app.staticTexts["Couldn’t verify either copy"])
        require(app.staticTexts["Last verified name, Alpha · Server account"])
        require(app.staticTexts["Saved iCloud versions, 2"])
        require(app.staticTexts["On this device, Unverified"])
        require(app.staticTexts["iCloud, Unverified"])
        XCTAssertFalse(repair.exists)
        XCTAssertFalse(app.buttons["Replace iCloud copy"].exists)
        tap(app.buttons["Decide later"])
        require(banner)
        require(id(A11y.listUndecryptable, in: app))
        XCTAssertFalse(app.otherElements[A11y.row(sample.issuer, "Server account")].exists)
    }

    func testTruncatedCloudRecordCannotReplaceTheVerifiedLocalAccount() {
        let account = SeedAccount(name: "alice", issuer: "Alpha", secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                                  type: "hotp", counter: 2)
        let app = openVault([account], cloud: .malformedAfterReview)
        let code = app.buttons[A11y.code("Alpha", "alice")]
        let banner = app.buttons[A11y.cloudReview]
        require(code)
        XCTAssertEqual(code.value as? String, "3 5 9 1 5 2")
        tap(banner)
        require(app.staticTexts["The secrets differ."])
        tap(app.buttons["Use iCloud copy"])
        require(app.staticTexts["The iCloud record is damaged or uses an unsupported format."])
        XCTAssertFalse(app.staticTexts["Nothing to review"].exists)
        tap(app.buttons["Decide later"])
        require(banner)
        require(code)
        XCTAssertEqual(code.value as? String, "3 5 9 1 5 2")
        XCTAssertFalse(app.otherElements[A11y.row("Alpha", "Server account")].exists)
    }

    func testChoosingCloudNameKeepsTheLargerLocalHOTPCounter() {
        let account = SeedAccount(name: "alice", issuer: "Alpha", secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                                  type: "hotp", counter: 2)
        let app = openVault([account], cloud: .counterConflict)
        let original = app.buttons[A11y.code("Alpha", "alice")]
        require(original)
        XCTAssertEqual(original.value as? String, "3 5 9 1 5 2")
        tap(app.buttons[A11y.cloudReview])
        require(app.staticTexts["Account details or counters differ."])
        tap(app.buttons["Use iCloud copy"])
        require(app.staticTexts["Nothing to review"])
        tap(app.buttons["Decide later"])
        let chosen = app.buttons[A11y.code("Alpha", "Server account")]
        require(chosen)
        XCTAssertFalse(original.exists)
        XCTAssertFalse(app.buttons[A11y.cloudReview].exists)
        XCTAssertEqual(chosen.value as? String, "3 5 9 1 5 2")
        tap(app.buttons[A11y.advanceHOTP])
        XCTAssertEqual(chosen.value as? String, "9 6 9 4 2 9")
    }

    func testConflictKeepLocalFromSettings() {
        let app = openVault([sample], cloud: .conflict)
        require(app.buttons[A11y.cloudReview])
        settings(app)
        scrollAndTap(app.buttons[A11y.prefsConflicts], in: app)
        tap(app.buttons["Keep on this device"])
        require(app.staticTexts["Nothing to review"])
        tap(app.buttons["Decide later"])
        goBack(app)
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
        XCTAssertFalse(app.otherElements[A11y.row(sample.issuer, "Server account")].exists)
        XCTAssertFalse(app.buttons[A11y.cloudReview].exists)
    }
}
#endif
