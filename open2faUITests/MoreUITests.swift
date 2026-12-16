#if !targetEnvironment(macCatalyst)
import XCTest

@MainActor
final class MoreUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testMigrationPasswordFollowsKeyboard() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Requires iPhone keyboard") }
        let password = "correct horse battery"
        let account = SeedAccount(name: "alice", issuer: "Old vault", secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                                  type: "hotp", counter: 1)
        let app = launchApp(seedPassword: password, accounts: [account], legacyVault: true)
        let hint = app.staticTexts["Enter your password once to upgrade encryption"]
        XCTAssertTrue(hint.waitForExistence(timeout: 10))
        let center = hint.frame.midY
        XCTAssertEqual(center, app.frame.midY, accuracy: 45)
        capture("Migration")

        typeSecure(password, into: app.secureTextFields[A11y.loginPassword])
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 3))
        XCTAssertLessThan(hint.frame.midY, center - 60)
        let submit = app.buttons[A11y.loginSubmit]
        XCTAssertLessThanOrEqual(submit.frame.maxY, keyboard.frame.minY)
        capture("Migration-Keyboard")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 3))
        XCTAssertEqual(hint.frame.midY, center, accuracy: 3)
        submit.tap()
        XCTAssertTrue(app.buttons[A11y.listAdd].firstMatch.waitForExistence(timeout: 15))
        let code = app.buttons[A11y.code("Old vault", "alice")]
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        XCTAssertEqual(code.value as? String, "2 8 7 0 8 2")
    }

    func testReconnectBannerLeavesSettingsAndDockAccessible() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Requires compact list") }
        let accounts = (1...12).map { SeedAccount(name: "Sample \($0)", issuer: "Mail", secret: "JBSWY3DPEHPK3PXP") }
        let app = launchApp(seedPassword: "correct horse battery", accounts: accounts, biometrics: .success,
                            cloud: .sameVault, defaults: ["cloudReconnect": true])
        let banner = app.buttons[A11y.cloudStatus]
        XCTAssertTrue(banner.waitForExistence(timeout: 12))
        let gear = app.buttons[A11y.listPreferences]
        XCTAssertTrue(gear.isHittable)
        XCTAssertGreaterThanOrEqual(banner.frame.minY, gear.frame.maxY)
        let addButton = app.buttons[A11y.listAdd].firstMatch
        let bottomGap = app.frame.maxY - addButton.frame.maxY
        if app.frame.height > 2 * app.frame.width {
            XCTAssertTrue((20...36).contains(bottomGap), "Unexpected home indicator gap: \(bottomGap)")
        } else {
            XCTAssertEqual(bottomGap, 16, accuracy: 2)
        }
        XCTAssertEqual(id(A11y.dockSearch, in: app).frame.midY, addButton.frame.midY, accuracy: 2)
        capture("Reconnect-List")

        gear.tap()
        XCTAssertTrue(app.buttons[A11y.prefsKeepSyncOff].waitForExistence(timeout: 5))
        XCTAssertFalse(banner.exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(banner.waitForExistence(timeout: 5))
        banner.tap()
        let reconnect = app.buttons[A11y.prefsReconnect]
        let keepOff = app.buttons[A11y.prefsKeepSyncOff]
        XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
        XCTAssertFalse(reconnect.frame.intersects(keepOff.frame))
        XCTAssertEqual(app.staticTexts[A11y.prefsSyncStatus].label, "Sync is off on this device.")
        capture("Reconnect-Settings")
        reconnect.tap()
        let choice = app.alerts["iCloud already has a vault"]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.buttons["Cancel"].tap()
        keepOff.tap()
        XCTAssertTrue(app.switches[A11y.prefsSync].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(reconnect.exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        XCTAssertFalse(banner.exists)
    }

    func testRussianReconnectOnEmptyVault() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Requires compact list") }
        let app = launchApp(seedPassword: "correct horse battery", biometrics: .success, cloud: .empty,
                            defaults: ["cloudReconnect": true], language: "ru")
        let banner = app.buttons[A11y.cloudStatus]
        XCTAssertTrue(banner.waitForExistence(timeout: 12))
        banner.tap()
        let reconnect = app.buttons[A11y.prefsReconnect]
        XCTAssertTrue(reconnect.waitForExistence(timeout: 5))
        let keepOff = app.buttons[A11y.prefsKeepSyncOff]
        XCTAssertLessThanOrEqual(reconnect.frame.maxY, keepOff.frame.minY)
        capture("Reconnect-Russian")
        reconnect.tap()
        let toggle = app.switches[A11y.prefsSync].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")
    }

    func testUnreadableVaultDoesNotInviteFirstAccount() {
        let app = launchApp(seedPassword: "correct horse battery", biometrics: .success, broken: 2)
        XCTAssertTrue(app.buttons[A11y.listAdd].firstMatch.waitForExistence(timeout: 12))
        let banner = app.staticTexts[A11y.listUndecryptable]
        capture("Unreadable")
        XCTAssertTrue(banner.waitForExistence(timeout: 3))
        XCTAssertTrue(banner.label.contains("2"))
        XCTAssertFalse(app.staticTexts["No accounts yet"].exists)
        XCTAssertFalse(id(A11y.listEmpty, in: app).exists)
    }

    func testResetFiltersRestoresReadableAccounts() {
        let app = launchApp(seedPassword: "correct horse battery", accounts: [
            SeedAccount(name: "alice", issuer: "Alpha", secret: "JBSWY3DPEHPK3PXP"),
            SeedAccount(name: "bob", issuer: "Beta", secret: "JBSWY3DPEHPK3PXP")
        ], biometrics: .success, broken: 1)
        XCTAssertTrue(app.staticTexts[A11y.listUndecryptable].waitForExistence(timeout: 12))
        let search = id(A11y.dockSearch, in: app)
        search.tap()
        search.typeText("nothing")
        let reset = app.buttons[A11y.resetFilters]
        XCTAssertTrue(reset.waitForExistence(timeout: 3))
        reset.tap()
        XCTAssertTrue(app.otherElements[A11y.row("Alpha", "alice")].waitForExistence(timeout: 3))
        XCTAssertTrue(app.otherElements[A11y.row("Beta", "bob")].exists)
    }

    func testLandscapePinnedFilterCanBeResetInPortrait() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Requires a large iPhone") }
        let app = launchApp(seedPassword: "correct horse battery", accounts: [
            SeedAccount(name: "alice", issuer: "Alpha", secret: "JBSWY3DPEHPK3PXP")
        ], biometrics: .success)
        rotateForTest(.landscapeLeft)
        let pinned = app.buttons[A11y.sidebarPinned]
        XCTAssertTrue(pinned.waitForExistence(timeout: 10), "Run on a Pro Max iPhone supporting regular width in landscape")
        pinned.tap()
        let reset = app.buttons[A11y.resetFilters]
        XCTAssertTrue(reset.waitForExistence(timeout: 4))
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(pinned.waitForNonExistence(timeout: 4))
        XCTAssertTrue(reset.waitForExistence(timeout: 4))
        reset.tap()
        XCTAssertTrue(app.otherElements[A11y.row("Alpha", "alice")].waitForExistence(timeout: 4))
    }

    func testSingleAccountBackupDescription() {
        let app = launchApp(seedPassword: "correct horse battery", accounts: [
            SeedAccount(name: "alice", issuer: "Alpha", secret: "JBSWY3DPEHPK3PXP")
        ], biometrics: .success)
        let preferences = app.buttons[A11y.listPreferences].firstMatch
        XCTAssertTrue(preferences.waitForExistence(timeout: 12))
        preferences.tap()
        id(A11y.prefsExport, in: app).tap()
        XCTAssertTrue(app.secureTextFields[A11y.exportPassword].waitForExistence(timeout: 5))
        capture("Export")
        XCTAssertTrue(app.staticTexts["Accounts in the encrypted file — 1"].exists)
    }

    func testHOTPFeedbackClearsAcrossSettings() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Requires compact list") }
        let app = launchApp(seedPassword: "correct horse battery", accounts: [
            SeedAccount(name: "alice", issuer: "Alpha", secret: "JBSWY3DPEHPK3PXP", type: "hotp", counter: 1)
        ], biometrics: .success)
        let code = app.buttons[A11y.code("Alpha", "alice")]
        XCTAssertTrue(code.waitForExistence(timeout: 12))
        code.tap()
        app.buttons[A11y.listPreferences].firstMatch.tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 4))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Next code"].waitForExistence(timeout: 3))
        XCTAssertFalse(id(A11y.copiedToast, in: app).exists)
    }

    func testMixedPeriodAccessibilityValueFollowsClock() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Requires compact list") }
        let app = launchApp(seedPassword: "correct horse battery", accounts: [
            SeedAccount(name: "alice", issuer: "Alpha", secret: "JBSWY3DPEHPK3PXP", period: 60),
            SeedAccount(name: "bob", issuer: "Beta", secret: "JBSWY3DPEHPK3PXP")
        ], biometrics: .success, defaults: ["hideCodesUntilTap": true])
        let code = app.buttons[A11y.code("Alpha", "alice")]
        XCTAssertTrue(code.waitForExistence(timeout: 12))
        let initialValue = try XCTUnwrap(code.value as? String)
        XCTAssertTrue(initialValue.hasPrefix("Hidden, Time left"))
        let changed = NSPredicate(format: "value != %@ AND value BEGINSWITH 'Hidden, Time left'", initialValue)
        let updatedValue = XCTNSPredicateExpectation(predicate: changed, object: code)
        wait(for: [updatedValue], timeout: 4)
    }

    func testMaskedCodeAndCountdownAccessibility() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Requires compact list") }
        let app = launchApp(seedPassword: "correct horse battery", accounts: [
            SeedAccount(name: "alice", issuer: "Alpha", secret: "JBSWY3DPEHPK3PXP")
        ], biometrics: .success, defaults: ["hideCodesUntilTap": true])
        let code = app.buttons[A11y.code("Alpha", "alice")]
        XCTAssertTrue(code.waitForExistence(timeout: 12))
        XCTAssertEqual(code.value as? String, "Hidden")
        XCTAssertTrue(code.label.contains("Show code"))
        code.tap()
        XCTAssertTrue(code.label.contains("Copy code"))
        XCTAssertEqual((code.value as? String)?.filter(\.isNumber).count, 6)
        let timer = id(A11y.liveCyclePill, in: app)
        XCTAssertEqual(timer.label, "Time left")
        XCTAssertTrue((timer.value as? String)?.contains(where: \.isNumber) == true)
    }

    func testU5HOTP() {
        let app = unlockedWithContextMenu()
        id(A11y.listAdd, in: app).tap()
        let manual = id(A11y.addSheetManual, in: app)
        XCTAssertTrue(manual.waitForExistence(timeout: 5))
        manual.tap()
        typeSecure("hot", into: app.textFields[A11y.addName])
        typeSecure("JBSWY3DPEHPK3PXP", into: app.textFields[A11y.addSecret])
        let hotp = app.buttons["HOTP"]
        XCTAssertTrue(hotp.waitForExistence(timeout: 5))
        hotp.tap()
        XCTAssertTrue(app.textFields[A11y.addCounter].waitForExistence(timeout: 3))
        let save = id(A11y.addSave, in: app)
        scrollTo(save, in: app)
        save.tap()
        let row = id(A11y.row("", "hot"), in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let code = app.buttons[A11y.code("", "hot")]
        let previous = code.value as? String
        XCTAssertNotNil(previous)
        row.press(forDuration: 1)
        id(A11y.menuNext, in: app).tap()
        XCTAssertNotEqual(code.value as? String, previous)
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
        if UIDevice.current.userInterfaceIdiom == .phone {
            let keyboard = app.keyboards.firstMatch
            XCTAssertTrue(keyboard.waitForExistence(timeout: 3))
            XCTAssertLessThanOrEqual(app.buttons[A11y.listAdd].firstMatch.frame.maxY, keyboard.frame.minY)
            capture("Search-Keyboard")
        }
        XCTAssertTrue(app.otherElements[A11y.row("GitHub", "alice")].waitForExistence(timeout: 3))
        XCTAssertFalse(app.otherElements[A11y.row("Bank", "cara")].exists)
    }

    func testSwipeFavoriteAndCopyAtEndOfListKeepRowsStable() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Requires compact list") }
        let accounts = (1...18).map { SeedAccount(name: "Sample \($0)", issuer: "Mail", secret: "JBSWY3DPEHPK3PXP") }
        let app = launchApp(seedPassword: "correct horse battery", accounts: accounts, biometrics: .success)
        func row(_ n: Int) -> XCUIElement { app.otherElements[A11y.row("Mail", "Sample \(n)")] }
        XCTAssertTrue(row(4).waitForExistence(timeout: 10))
        capture("FloatingSearch")
        let top = row(1).frame.minY
        let original = row(4).frame.minY
        let start = row(4).coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 90, dy: 0)))
        XCTAssertTrue(app.buttons["Favorite"].waitForExistence(timeout: 3))
        capture("SwipeFavorite")
        app.buttons["Favorite"].tap()
        XCTAssertEqual(row(4).frame.minY, top, accuracy: 2)
        XCTAssertLessThan(row(1).frame.minY, row(2).frame.minY)
        XCTAssertLessThan(row(2).frame.minY, row(3).frame.minY)
        capture("FavoritePinned")
        let pinned = row(4).coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5))
        let end = row(4).coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
        pinned.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertEqual(row(1).frame.minY, top, accuracy: 2)
        XCTAssertEqual(row(4).frame.minY, original, accuracy: 2)
        capture("FavoriteRemoved")
        row(1).swipeLeft()
        XCTAssertTrue(app.buttons["Details"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Delete"].exists)
        capture("SwipeDetails")
        row(1).swipeRight()
        app.swipeUp()
        app.swipeUp()
        let last = row(18)
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        XCTAssertTrue(last.isHittable)
        XCTAssertLessThanOrEqual(last.frame.maxY, app.buttons[A11y.listAdd].firstMatch.frame.minY)
        // Keep the tap and geometry checks away from the OTP rollover. A
        // separate clipboard test verifies what happens at the deadline.
        let timer = id(A11y.liveCyclePill, in: app)
        let phase = NSPredicate(format: "value MATCHES %@", "^([5-9]|[12][0-9]|30) s$")
        let ready = XCTNSPredicateExpectation(predicate: phase, object: timer)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 7), .completed)
        capture("LastRow")
        let lastPosition = last.frame.minY
        let toast = app.descendants(matching: .any)[A11y.copiedToast].firstMatch
        app.buttons[A11y.code("Mail", "Sample 18")].tap()
        XCTAssertTrue(toast.exists || toast.waitForExistence(timeout: 3))
        capture("LastRow-Copied")
        XCTAssertLessThanOrEqual(last.frame.maxY, toast.frame.minY)
        XCTAssertEqual(last.frame.minY, lastPosition, accuracy: 2)
        XCTAssertTrue(toast.waitForNonExistence(timeout: 5))
        XCTAssertEqual(last.frame.minY, lastPosition, accuracy: 2)
    }

    func testU7FavoriteAndDelete() {
        let app = unlockedWithContextMenu(accounts: [SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")])
        let row = id(A11y.row("GitHub", "alice"), in: app)
        row.press(forDuration: 1)
        app.buttons[A11y.menuFavorite].tap()
        row.press(forDuration: 1)
        XCTAssertEqual(app.buttons[A11y.menuFavorite].label, "Unfavorite")
        app.buttons[A11y.menuDelete].tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(row.exists)
        row.press(forDuration: 1)
        app.buttons[A11y.menuDelete].tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertFalse(row.waitForExistence(timeout: 2))
    }

    func testU8Edit() {
        let app = unlockedWithContextMenu(accounts: [SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")])
        id(A11y.row("GitHub", "alice"), in: app).press(forDuration: 1)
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
        let renamed = id(A11y.row("GitHub", "alice2"), in: app)
        XCTAssertTrue(renamed.waitForExistence(timeout: 5))
    }

    func testTagOnlyEditSurvivesReopeningEditor() {
        let app = unlockedWithContextMenu(accounts: [SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")])
        let row = id(A11y.row("GitHub", "alice"), in: app)
        row.press(forDuration: 1)
        id(A11y.menuEdit, in: app).tap()
        let tags = app.textFields[A11y.editTags]
        scrollTo(tags, in: app)
        typeSecure("tag-only", into: tags)
        let save = id(A11y.editSave, in: app)
        scrollTo(save, in: app)
        save.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1)
        id(A11y.menuEdit, in: app).tap()
        scrollTo(tags, in: app)
        XCTAssertEqual(tags.value as? String, "tag-only")
    }

    func testExhaustedHOTPCounterShowsError() {
        let app = unlockedWithContextMenu(accounts: [SeedAccount(name: "counter", issuer: "Test", secret: "JBSWY3DPEHPK3PXP",
                                                  type: "hotp", counter: .max)])
        let row = id(A11y.row("Test", "counter"), in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1)
        id(A11y.menuNext, in: app).tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.alerts["Error"].staticTexts["The HOTP counter has reached its limit. There is no next code."].exists)
        dismissAlert(button: "OK", in: app)
        XCTAssertTrue(row.exists)
    }

    func testU9CopyAndU10Hide() {
        let app = unlockedWithContextMenu(accounts: [SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP",
                                                  type: "hotp", counter: 1)])
        let code = app.buttons.matching(NSPredicate(format: "identifier IN %@",
                                                     [A11y.code("GitHub", "alice"), A11y.row("GitHub", "alice")])).firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        let digits = (code.value as? String)?.replacingOccurrences(of: " ", with: "")
        XCTAssertEqual(digits?.count, 6)
        id(A11y.listPreferences, in: app).tap()
        tapSwitch(A11y.prefsHide, in: app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        XCTAssertEqual(code.value as? String, "Hidden")
        code.press(forDuration: 1)
        id(A11y.menuCopy, in: app).tap()
        let search = app.searchFields.firstMatch
        search.tap()
        search.press(forDuration: 1)
        let paste = pasteItem(in: app)
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        let pasted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", digits ?? ""), object: search)
        XCTAssertEqual(XCTWaiter.wait(for: [pasted], timeout: 5), .completed)
    }

    func testU11LockTimeout() {
        // This scenario measures the scene transition after unlocking an existing test vault.
        let password = "7"
        let quick = launchApp(seedPassword: password, lockTimeout: 0)
        unlock(quick, password: password)
        leaveAndReturn(quick)
        XCTAssertTrue(quick.secureTextFields[A11y.loginPassword].waitForExistence(timeout: 10))
        quick.terminate()
        let slow = launchApp(seedPassword: password, lockTimeout: 60)
        unlock(slow, password: password)
        leaveAndReturn(slow)
        XCTAssertTrue(id(A11y.listAdd, in: slow).waitForExistence(timeout: 10))
    }

    func testU12ChangePassword() {
        let app = unlocked()
        id(A11y.listPreferences, in: app).tap()
        id(A11y.prefsChange, in: app).tap()
        typeSecure("wrong password!!", into: app.secureTextFields[A11y.changeCurrent])
        typeSecure("correct horse battery", into: app.secureTextFields[A11y.changeNew])
        typeSecure("correct horse battery", into: app.secureTextFields[A11y.changeConfirm])
        scrollTo(app.buttons[A11y.changeSubmit], in: app)
        app.buttons[A11y.changeSubmit].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 15))
        app.alerts.buttons["OK"].tap()
    }

    func testU13ExportAndRestoreFromFiles() {
        // RFC 4226 counter 1 gives 287082. Verify the restored value as well as the filename.
        let account = SeedAccount(name: "alice", issuer: "GitHub", secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                                  type: "hotp", counter: 1, favorite: true, tags: ["Work"])
        let app = unlocked(accounts: [account])
        id(A11y.listPreferences, in: app).tap()
        id(A11y.prefsExport, in: app).tap()
        typeSecure("wrong password!!", into: app.secureTextFields[A11y.exportPassword])
        app.buttons[A11y.exportSubmit].tap()
        XCTAssertTrue(app.alerts["Error"].waitForExistence(timeout: 10))
        dismissAlert(button: "OK", in: app)
        let field = app.secureTextFields[A11y.exportPassword]
        deleteText(in: field, count: "wrong password!!".count)
        typeSecure("correct horse battery", into: field)
        app.buttons[A11y.exportSubmit].tap()
        let name = "Open2FA-Export-" + UUID().uuidString
        saveToLocalFiles(in: app, name: name)
        XCTAssertTrue(app.alerts["Exported!"].waitForExistence(timeout: 10))
        dismissAlert(button: "OK", in: app)
        let saved = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Last backup:'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 6))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons[A11y.listAdd].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons[A11y.listBackup].exists)
        app.terminate()

        // Each launch starts with a new in-memory vault. Only the exported file survives.
        let restored = launchApp()
        let restore = restored.buttons[A11y.onboardingRestore]
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        restore.tap()
        let file = restored.buttons[A11y.onboardingRestoreFile]
        XCTAssertTrue(file.waitForExistence(timeout: 6))
        if !file.isHittable { restored.buttons[A11y.onboardingRestoreCloud].swipeUp() }
        file.tap()
        typeSecure("correct horse battery", into: restored.secureTextFields[A11y.importPassword])
        let read = restored.buttons[A11y.importSubmit]
        scrollTo(read, in: restored)
        read.tap()
        chooseLocalFile(name: name, in: restored)
        let confirm = restored.buttons[A11y.importConfirm]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        XCTAssertTrue(restored.staticTexts["GitHub (alice)"].exists)
        XCTAssertTrue(confirm.isEnabled)
        confirm.tap()
        XCTAssertTrue(restored.alerts["Open2FA"].waitForExistence(timeout: 10))
        dismissAlert(button: "OK", in: restored)
        XCTAssertTrue(restored.alerts.firstMatch.waitForNonExistence(timeout: 3))
        let code = restored.buttons[A11y.code("GitHub", "alice")]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        XCTAssertEqual(code.value as? String, "2 8 7 0 8 2")
        XCTAssertTrue(restored.buttons[A11y.filterPill("Work")].exists)
    }

    func testSelectTwoFASBackupInFiles() {
        let fixture = PickerFixture("""
        {"services":[
            {"secret":"MY======","name":"Picker account","otp":{"issuer":"UI fixture","tokenType":"TOTP"}},
            {"name":"Missing secret","otp":{"issuer":"UI fixture","tokenType":"TOTP"}}
        ]}
        """, format: .twoFAS)
        let app = launchApp(seedPassword: "correct horse battery", document: fixture)
        saveToLocalFiles(in: app)
        unlock(app)
        id(A11y.listPreferences, in: app).tap()
        id(A11y.prefsImport, in: app).tap()
        id(A11y.importSubmit, in: app).tap()

        chooseLocalFile(name: fixture.name, in: app)
        let confirm = app.buttons[A11y.importConfirm]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["UI fixture (Picker account)"].exists)
        XCTAssertTrue(app.staticTexts["Row 2 — Missing or invalid secret"].exists)
        XCTAssertTrue(app.staticTexts["Unreadable accounts — 1"].exists)
        XCTAssertTrue(app.staticTexts["Skipped accounts — 1"].exists)
        scrollTo(confirm, in: app)
        confirm.tap()
        dismissAlert(button: "OK", in: app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(id(A11y.row("UI fixture", "Picker account"), in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(id(A11y.row("UI fixture", "Missing secret"), in: app).exists)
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

    func testUnverifiedCloudAccountsHaveDistinctReferencesAndIndividualRetries() {
        let app = launchApp(seedPassword: "correct horse battery", biometrics: .success, cloud: .unverified)
        let banner = app.buttons[A11y.cloudReview]
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        banner.tap()
        let retry = app.buttons.matching(NSPredicate(format: "label == %@", "Check again"))
        XCTAssertTrue(retry.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(retry.count, 3)
        let references = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", A11y.conflictDetailsPrefix))
        XCTAssertEqual(Set(references.allElementsBoundByIndex.map(\.label)).count, 3)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "Couldn’t verify the iCloud copy")).count, 1)
        XCTAssertFalse(app.buttons["Use iCloud copy"].exists)
        XCTAssertFalse(app.buttons["Keep on this device"].exists)
        retry.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Checked again. Sync is still paused."].waitForExistence(timeout: 5))
        XCTAssertEqual(retry.count, 3)
        capture("Unverified")
        let shortcut = app.buttons[A11y.conflictShortcutsID]
        XCTAssertTrue(shortcut.exists)
        scrollTo(shortcut, in: app)
        shortcut.tap()
        XCTAssertTrue(shortcut.label.contains("Copied"))
        app.buttons["Postpone on this device"].tap()
        XCTAssertTrue(app.buttons["Review now"].waitForExistence(timeout: 4))
        XCTAssertEqual(retry.count, 2)
        app.buttons["Review now"].tap()
        XCTAssertEqual(retry.count, 3)
    }

    func testRussianCloudRepairRequiresConfirmationAndPreservesOtherConflicts() {
        let account = SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")
        let app = launchApp(seedPassword: "correct horse battery", accounts: [account], biometrics: .success,
                            cloud: .unverified, language: "ru")
        let banner = app.buttons[A11y.cloudReview]
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        banner.tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", A11y.conflictDetailsPrefix))
        let named = rows.matching(NSPredicate(format: "label CONTAINS 'GitHub'")).firstMatch
        XCTAssertTrue(named.waitForExistence(timeout: 5))
        named.tap()
        let replace = app.buttons["Заменить копию в iCloud"]
        XCTAssertTrue(replace.waitForExistence(timeout: 5))
        scrollTo(replace, in: app)
        capture("Repair-Russian")
        replace.tap()
        let confirmation = app.alerts["Заменить копию в iCloud?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 4))
        confirmation.buttons["Заменить копию в iCloud"].tap()
        XCTAssertTrue(named.waitForNonExistence(timeout: 5))
        XCTAssertEqual(rows.count, 2)
    }

    func testConflictBannerDefersThenAcceptsVerifiedServerVersion() {
        let app = unlocked(accounts: [SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")], cloud: .conflict)
        let banner = app.buttons[A11y.cloudReview]
        XCTAssertTrue(banner.waitForExistence(timeout: 5))
        banner.tap()
        XCTAssertTrue(app.staticTexts["The secrets differ."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["JBSWY3DPEHPK3PXP"].exists)
        app.buttons["Decide later"].tap()
        XCTAssertTrue(banner.waitForExistence(timeout: 5))
        banner.tap()
        let accept = app.buttons["Use iCloud copy"]
        XCTAssertTrue(accept.waitForExistence(timeout: 5))
        accept.tap()
        XCTAssertTrue(app.staticTexts["Nothing to review"].waitForExistence(timeout: 5))
        app.buttons["Decide later"].tap()
        XCTAssertTrue(app.otherElements[A11y.row("GitHub", "Server account")].waitForExistence(timeout: 5))
        XCTAssertFalse(banner.exists)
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

    func testTagFilterPillsAndSearch() {
        let app = unlocked(accounts: [
            SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP", tags: ["Work"]),
            SeedAccount(name: "bob", issuer: "Mail", secret: "JBSWY3DPEHPK3PXP", tags: ["Work"]),
            SeedAccount(name: "cara", issuer: "Bank", secret: "JBSWY3DPEHPK3PXP", tags: ["Finance"])
        ])
        let workPill = app.buttons[A11y.filterPill("Work")]
        XCTAssertTrue(workPill.waitForExistence(timeout: 5))
        workPill.tap()
        XCTAssertTrue(app.otherElements[A11y.row("GitHub", "alice")].waitForExistence(timeout: 3))
        XCTAssertTrue(app.otherElements[A11y.row("Mail", "bob")].exists)
        XCTAssertFalse(app.otherElements[A11y.row("Bank", "cara")].exists)
        XCTAssertTrue(workPill.isSelected)
        workPill.tap()
        XCTAssertTrue(app.otherElements[A11y.row("Bank", "cara")].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons[A11y.filterAll].isSelected)
        workPill.tap()
        XCTAssertTrue(app.otherElements[A11y.row("Bank", "cara")].waitForNonExistence(timeout: 3))

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Mail")
        XCTAssertTrue(app.otherElements[A11y.row("Mail", "bob")].waitForExistence(timeout: 3))
        XCTAssertFalse(app.otherElements[A11y.row("GitHub", "alice")].exists)

        let clear = app.buttons["Clear search"]
        XCTAssertTrue(clear.waitForExistence(timeout: 3))
        clear.tap()
        XCTAssertTrue(app.otherElements[A11y.row("GitHub", "alice")].waitForExistence(timeout: 3))
        XCTAssertFalse(app.otherElements[A11y.row("Bank", "cara")].exists)
        app.buttons[A11y.filterAll].tap()
        XCTAssertTrue(app.otherElements[A11y.row("Bank", "cara")].waitForExistence(timeout: 3))
    }

    func testCopyCodeShowsInlineCopiedAndToast() {
        let app = unlocked(accounts: [
            SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP", type: "hotp", counter: 1)
        ])
        let code = app.buttons[A11y.code("GitHub", "alice")]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        code.tap()
        XCTAssertTrue(app.descendants(matching: .any)[A11y.copiedToast].waitForExistence(timeout: 5))
    }

    func testAccountDetailMetadataPinAndDelete() {
        let app = unlockedWithContextMenu(accounts: [
            SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP", tags: ["Work"])
        ])
        let row = id(A11y.row("GitHub", "alice"), in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1)
        id(A11y.menuDetails, in: app).tap()

        XCTAssertTrue(app.buttons[A11y.detailPin].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons[A11y.detailShortcutsID].exists)
        app.buttons[A11y.detailPin].tap()

        let deleteBtn = app.buttons[A11y.detailDelete]
        scrollTo(deleteBtn, in: app)
        deleteBtn.tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(deleteBtn.exists)

        deleteBtn.tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(id(A11y.listEmpty, in: app).waitForExistence(timeout: 5))
    }

    func testRevealWithBiometricsReturnsToTheSameAccount() {
        let account = SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")
        let app = launchApp(seedPassword: "correct horse battery", accounts: [account], biometrics: .success,
                            simulateInteractions: true)
        let row = app.otherElements[A11y.row("GitHub", "alice")]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.swipeLeft()
        app.buttons["Details"].tap()
        let reveal = app.buttons[A11y.detailRevealSecret]
        scrollTo(reveal, in: app)
        reveal.tap()
        XCTAssertTrue(app.buttons[A11y.transferClose].waitForExistence(timeout: 8))
        app.buttons[A11y.transferClose].tap()
        XCTAssertTrue(reveal.waitForExistence(timeout: 5))
    }

    func testTransferQRAfterReauth() {
        let app = unlockedWithContextMenu(accounts: [
            SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")
        ])
        let row = id(A11y.row("GitHub", "alice"), in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1)
        id(A11y.menuDetails, in: app).tap()

        let reveal = app.buttons[A11y.detailRevealSecret]
        scrollTo(reveal, in: app)
        XCTAssertTrue(reveal.waitForExistence(timeout: 5))
        reveal.tap()

        let password = app.secureTextFields[A11y.authPassword]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        typeSecure("correct horse battery", into: password)
        app.buttons[A11y.authUnlock].tap()

        XCTAssertTrue(app.descendants(matching: .any)[A11y.transferQR].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)[A11y.transferTimer].exists)
        XCTAssertTrue(app.buttons[A11y.transferCopySecret].exists)
        app.buttons[A11y.transferClose].tap()
    }

    func testManualEntryTypeSwitchAndLivePreview() {
        let app = unlocked()
        id(A11y.listAdd, in: app).tap()
        let manual = id(A11y.addSheetManual, in: app)
        XCTAssertTrue(manual.waitForExistence(timeout: 5))
        manual.tap()

        typeSecure("gamer", into: app.textFields[A11y.addName])
        typeSecure("JBSWY3DPEHPK3PXP", into: app.textFields[A11y.addSecret])
        let preview = app.descendants(matching: .any)[A11y.addLivePreview]
        scrollTo(preview, in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))

        let steam = app.buttons["Steam Guard"]
        scrollTo(steam, in: app)
        steam.tap()
        scrollTo(preview, in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        app.buttons[A11y.addSubmit].tap()
        let code = app.buttons[A11y.code("", "gamer")]
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        XCTAssertEqual((code.value as? String)?.filter { !$0.isWhitespace }.count, 5)
    }

    private func unlockedWithContextMenu(accounts: [SeedAccount] = []) -> XCUIApplication {
        unlocked(accounts: accounts, staticMenus: true)
    }

    private func unlocked(accounts: [SeedAccount] = [], cloud: CloudMode = .off, staticMenus: Bool = false) -> XCUIApplication {
        let app = launchApp(seedPassword: "correct horse battery", accounts: accounts, cloud: cloud, staticMenus: staticMenus)
        unlock(app)
        return app
    }

    private func unlock(_ app: XCUIApplication, password: String = "correct horse battery") {
        let field = app.secureTextFields[A11y.loginPassword]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        typeSecure(password, into: field)
        XCTAssertEqual((field.value as? String)?.count, password.count)
        app.buttons[A11y.loginSubmit].tap()
        XCTAssertTrue(app.buttons[A11y.listAdd].firstMatch.waitForExistence(timeout: 20))
    }
}
#endif
