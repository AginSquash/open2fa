#if !targetEnvironment(macCatalyst)
import XCTest

@MainActor
final class WorkspaceUITests: VaultUITestCase {
    override func setUp() async throws {
        try await super.setUp()
        let isPad = await MainActor.run { UIDevice.current.userInterfaceIdiom == .pad }
        try XCTSkipUnless(isPad, "Requires the iPad workspace")
    }

    func testMixedPeriodsShowPerCardTimersAndFilterByType() throws {
        let app = launchApp(seedPassword: "correct horse battery", accounts: [
            SeedAccount(name: "short", issuer: "Alpha", secret: "JBSWY3DPEHPK3PXP"),
            SeedAccount(name: "long", issuer: "Beta", secret: "JBSWY3DPEHPK3PXP", tags: ["Slow"], period: 60),
            SeedAccount(name: "counter", issuer: "Gamma", secret: "JBSWY3DPEHPK3PXP", type: "hotp", tags: ["Counter"])
        ], biometrics: .success)
        let timers = app.descendants(matching: .any).matching(identifier: A11y.rowCountdown)
        XCTAssertTrue(timers.firstMatch.waitForExistence(timeout: 12))
        XCTAssertEqual(timers.count, 2)
        XCTAssertEqual(timers.firstMatch.label, "Time left")
        for timer in timers.allElementsBoundByIndex {
            let seconds = (timer.value as? String).flatMap { Int($0.prefix(while: \.isNumber)) }
            XCTAssertTrue((1...60).contains(try XCTUnwrap(seconds)))
        }
        XCTAssertFalse(id(A11y.liveCyclePill, in: app).exists)
        capture("Mixed")
        let add = app.buttons[A11y.listAdd]
        let inspector = app.buttons[A11y.toggleInspector]
        let initialX = add.frame.midX
        app.buttons[A11y.sidebarTag("Slow")].tap()
        let timer = id(A11y.liveCyclePill, in: app)
        require(timer)
        XCTAssertLessThanOrEqual(timer.frame.maxX, id(A11y.dockSearch, in: app).frame.minX)
        XCTAssertEqual(add.frame.midX, initialX, accuracy: 1)
        XCTAssertLessThanOrEqual(add.frame.maxX, inspector.frame.minX)
        XCTAssertEqual(timers.count, 0)
        app.buttons[A11y.sidebarTag("Counter")].tap()
        XCTAssertFalse(timer.exists)
        XCTAssertEqual(add.frame.midX, initialX, accuracy: 1)
        XCTAssertEqual(timers.count, 0)
    }

    func testInspectorMasksReplacementAccount() throws {
        rotateForTest(.landscapeLeft)
        let app = launchApp(seedPassword: "correct horse battery", accounts: [
            SeedAccount(name: "alice", issuer: "Alpha", secret: "JBSWY3DPEHPK3PXP"),
            SeedAccount(name: "bob", issuer: "Beta", secret: "JBSWY3DPEHPK3PXP")
        ], biometrics: .success, defaults: ["hideCodesUntilTap": true])
        let first = app.otherElements[A11y.row("Alpha", "alice")]
        let second = app.otherElements[A11y.row("Beta", "bob")]
        XCTAssertTrue(first.waitForExistence(timeout: 12))
        first.buttons["Details"].tap()
        let copy = app.buttons[A11y.detailCopy]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        let detail = id(A11y.detailCode, in: app)
        XCTAssertEqual(detail.value as? String, "Hidden")
        copy.tap()
        XCTAssertEqual((detail.value as? String)?.filter(\.isNumber).count, 6)
        second.buttons["Details"].tap()
        XCTAssertTrue(app.staticTexts.matching(identifier: "Beta").count >= 2)
        XCTAssertEqual(detail.value as? String, "Hidden")
        XCTAssertEqual(copy.label, "Show code")
    }

    func testFilteringClosesHiddenInspectorAndSelectsVisibleCard() {
        rotateForTest(.landscapeLeft)
        let other = SeedAccount(name: "bob", issuer: "Beta", secret: sample.secret, tags: ["Work"])
        let app = openVault([sample, other])
        let first = app.otherElements[A11y.row(sample.issuer, sample.name)]
        tap(first.buttons["Details"])
        let copy = app.buttons[A11y.detailCopy]
        require(copy)
        tap(app.buttons[A11y.sidebarTag("Work")])
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5))
        XCTAssertFalse(first.exists)
        tap(app.buttons[A11y.toggleInspector])
        require(copy)
        XCTAssertGreaterThanOrEqual(app.staticTexts.matching(identifier: "Beta").count, 2)
        tap(app.buttons[A11y.toggleInspector])
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5))
    }

    func testKeyboardShortcutsWhileSearchHasFocus() {
        let app = openVault([sample])
        let field = id(A11y.dockSearch, in: app)
        let keyboard = app.keyboards.firstMatch
        focusForShortcuts(field, typing: "a")
        if #unavailable(iOS 27) {
            // iPadOS 26 can type a literal comma when the software keyboard
            // still owns the field. Establish hardware navigation first.
            field.typeKey(.rightArrow, modifierFlags: [])
            XCTAssertEqual(field.value as? String, "a")
        }
        app.typeKey(",", modifierFlags: [.command, .alternate])
        require(app.buttons[A11y.prefsTimeout])
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4))
        tap(app.buttons["Done"])
        require(field)
        XCTAssertEqual(field.value as? String, "a")
        XCTAssertFalse(keyboard.exists)
        // Use the physical keyboard for the whole settings → find → add sequence.
        app.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(hasKeyboardFocus(field))
        app.typeKey("n", modifierFlags: .command)
        require(app.buttons[A11y.addSheetManual])
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4))
        capture("Workspace-AddFromKeyboard")
        tap(app.buttons["Close"])
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
        XCTAssertEqual(field.value as? String, "a")
        XCTAssertFalse(keyboard.exists)
    }

    func testOtherShortcutsLeaveAnOpenAccountDraftInPlace() {
        let app = openVault([sample])
        let field = id(A11y.dockSearch, in: app)
        focusForShortcuts(field, typing: "a")
        app.typeKey("n", modifierFlags: .command)
        tap(app.buttons[A11y.addSheetManual])
        let name = app.textFields[A11y.addName]
        tap(name)
        name.typeText("2FA")
        XCTAssertEqual(name.value as? String, "2FA")
        // Finish on-screen entry before sending hardware shortcuts.
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            tap(keyboard.buttons["Hide keyboard"])
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4))
        }
        app.typeKey(",", modifierFlags: [.command, .alternate])
        XCTAssertFalse(app.buttons[A11y.prefsTimeout].exists)
        XCTAssertEqual(name.value as? String, "2FA")
        app.typeKey("n", modifierFlags: .command)
        XCTAssertEqual(name.value as? String, "2FA")
        goBack(app)
        tap(app.buttons["Close"])
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
        XCTAssertEqual(field.value as? String, "a")
        XCTAssertFalse(app.buttons[A11y.addSheetManual].exists)
        XCTAssertFalse(app.buttons[A11y.prefsTimeout].exists)
        capture("Workspace-After-Draft")
        app.typeKey(",", modifierFlags: [.command, .alternate])
        require(app.buttons[A11y.prefsTimeout])
        tap(app.buttons["Done"])
        require(field)
        XCTAssertFalse(app.buttons[A11y.addSheetManual].exists)
        XCTAssertFalse(app.otherElements[A11y.row("", "2FA")].exists)
    }

    func testWorkspaceCommandsCannotChangeTheListUnderSettings() {
        rotateForTest(.landscapeLeft)
        let pinned = SeedAccount(name: "bob", issuer: "Beta", secret: sample.secret, favorite: true)
        let app = openVault([sample, pinned])
        let field = id(A11y.dockSearch, in: app)
        let first = app.otherElements[A11y.row(sample.issuer, sample.name)]
        let second = app.otherElements[A11y.row(pinned.issuer, pinned.name)]
        focusForShortcuts(field, typing: "a")
        require(first)
        require(second)
        app.typeKey(",", modifierFlags: [.command, .alternate])
        require(app.buttons[A11y.prefsTimeout])
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4))
        app.typeKey("2", modifierFlags: .command)
        app.typeKey("i", modifierFlags: .command)
        app.typeKey("f", modifierFlags: .command)
        app.typeKey("n", modifierFlags: .command)
        require(app.buttons[A11y.prefsTimeout])
        tap(app.buttons["Done"])
        require(field)
        capture("Workspace-After-Settings-Commands")
        require(first)
        require(second)
        XCTAssertEqual(field.value as? String, "a")
        XCTAssertFalse(app.buttons[A11y.detailCopy].exists)
        XCTAssertFalse(app.buttons[A11y.addSheetManual].exists)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
    }

    func testInspectorEditsAndDeletesOnlyTheSelectedCard() {
        rotateForTest(.landscapeLeft)
        let other = SeedAccount(name: "bob", issuer: "Beta", secret: sample.secret)
        let app = openVault([sample, other])
        let original = app.otherElements[A11y.row(sample.issuer, sample.name)]
        let untouched = app.otherElements[A11y.row(other.issuer, other.name)]
        tap(original.buttons["Details"])
        let edit = app.buttons[A11y.detailEdit]
        tap(edit)
        let name = app.textFields[A11y.editName]
        require(name)
        deleteText(in: name, count: sample.name.count)
        typeSecure("new", into: name)
        tap(app.buttons[A11y.editSave])
        let updated = app.otherElements[A11y.row(sample.issuer, "new")]
        require(updated)
        XCTAssertFalse(original.exists)
        require(untouched)
        require(edit)
        let delete = app.buttons[A11y.detailDelete]
        if !delete.isHittable { app.buttons[A11y.detailCopy].swipeUp() }
        tap(delete)
        dismissAlert(button: "Cancel", in: app)
        require(updated)
        tap(delete)
        dismissAlert(button: "Delete", in: app)
        XCTAssertTrue(updated.waitForNonExistence(timeout: 5))
        XCTAssertTrue(edit.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Account not found"].exists)
        tap(untouched.buttons["Details"])
        require(edit)
        XCTAssertGreaterThanOrEqual(app.staticTexts.matching(identifier: other.issuer).count, 2)

        // The workspace hosts this editor outside the inspector so that it
        // survives a size class change. The two presentations must close together.
        tap(edit)
        scrollAndTap(app.buttons[A11y.editDelete], in: app)
        dismissAlert(button: "Delete", in: app)
        XCTAssertTrue(untouched.waitForNonExistence(timeout: 5))
        XCTAssertTrue(edit.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Account not found"].exists)
        tap(app.buttons[A11y.toggleInspector])
        require(app.staticTexts["Select an account"])
        XCTAssertFalse(app.buttons[A11y.detailCopy].exists)
    }

    func testToolbarSearchAndClearCanBeTappedAwayFromTheLabel() throws {
        let app = openVault([sample])
        let field = id(A11y.dockSearch, in: app)
        let card = app.otherElements[A11y.row(sample.issuer, sample.name)]
        require(field)
        require(card)
        XCTAssertGreaterThanOrEqual(field.frame.height, 44)
        let center = CGVector(dx: 0.5, dy: 0.5)
        field.coordinate(withNormalizedOffset: center).withOffset(CGVector(dx: 0, dy: -18)).tap()
        require(app.keyboards.firstMatch)
        field.typeText("nothing")
        require(app.buttons[A11y.resetFilters])
        XCTAssertFalse(card.exists)
        let clear = app.buttons["Clear search"]
        require(clear)
        XCTAssertGreaterThanOrEqual(clear.frame.height, 44)
        XCTAssertGreaterThanOrEqual(clear.frame.width, 44)
        XCTAssertLessThanOrEqual(field.frame.maxX, clear.frame.minX)
        try app.performAccessibilityAudit(for: [.hitRegion, .textClipped])
        clear.coordinate(withNormalizedOffset: center).withOffset(CGVector(dx: -18, dy: 0)).tap()
        require(card)
        XCTAssertFalse(clear.exists)
        XCTAssertFalse(app.buttons[A11y.resetFilters].exists)
    }

    func testCardMenuPinsRenamesAndConfirmsDeletion() {
        let other = SeedAccount(name: "bob", issuer: "Beta", secret: sample.secret)
        let app = launchApp(seedPassword: password, accounts: [sample, other], biometrics: .success, staticMenus: true)
        let first = app.otherElements[A11y.row(sample.issuer, sample.name)]
        let second = app.otherElements[A11y.row(other.issuer, other.name)]
        require(first, timeout: 12)
        first.press(forDuration: 1)
        tap(app.buttons[A11y.menuFavorite])
        tap(app.buttons[A11y.sidebarPinned])
        require(first)
        XCTAssertFalse(second.exists)
        first.press(forDuration: 1)
        XCTAssertEqual(app.buttons[A11y.menuFavorite].label, "Unfavorite")
        tap(app.buttons[A11y.menuEdit])
        let name = app.textFields[A11y.editName]
        require(name)
        deleteText(in: name, count: sample.name.count)
        typeSecure("new", into: name)
        tap(app.buttons[A11y.editSave])
        let renamed = app.otherElements[A11y.row(sample.issuer, "new")]
        require(renamed)
        XCTAssertFalse(first.exists)
        tap(renamed.buttons["Details"])
        let copy = app.buttons[A11y.detailCopy]
        require(copy)
        renamed.press(forDuration: 1)
        tap(app.buttons[A11y.menuDelete])
        tap(app.alerts.buttons["Cancel"])
        require(renamed)
        require(copy)
        renamed.press(forDuration: 1)
        tap(app.buttons[A11y.menuDelete])
        tap(app.alerts.buttons["Delete"])
        XCTAssertTrue(renamed.waitForNonExistence(timeout: 4))
        XCTAssertTrue(copy.waitForNonExistence(timeout: 4))
        tap(app.buttons[A11y.sidebarAll])
        require(second)
        XCTAssertFalse(renamed.exists)
    }

    func testCardMenuAdvancesCopiesAndOpensTheSameCounter() {
        let counter = SeedAccount(name: "counter", issuer: "Beta", secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                                  type: "hotp")
        let app = launchApp(seedPassword: password, accounts: [sample, counter], biometrics: .success, staticMenus: true)
        let card = app.otherElements[A11y.row(counter.issuer, counter.name)]
        require(card, timeout: 12)
        let code = id(A11y.code(counter.issuer, counter.name), in: app)
        XCTAssertEqual(code.value as? String, "7 5 5 2 2 4")
        card.press(forDuration: 1)
        tap(app.buttons[A11y.menuNext])
        XCTAssertEqual(code.value as? String, "2 8 7 0 8 2")
        card.press(forDuration: 1)
        tap(app.buttons[A11y.menuCopy])
        require(id(A11y.copiedToast, in: app))
        require(code)
        card.press(forDuration: 1)
        tap(app.buttons[A11y.menuDetails])
        require(app.buttons[A11y.detailNextHOTP])
        XCTAssertEqual(id(A11y.detailCode, in: app).value as? String, "2 8 7 0 8 2")
    }

    func testHardwareSearchClearAndPinShortcuts() {
        let pinned = SeedAccount(name: "bob", issuer: "Beta", secret: sample.secret, favorite: true)
        let app = openVault([sample, pinned])
        let first = app.otherElements[A11y.row(sample.issuer, sample.name)]
        let second = app.otherElements[A11y.row(pinned.issuer, pinned.name)]
        let field = id(A11y.dockSearch, in: app)
        require(first)
        focusForShortcuts(field)
        field.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(first.waitForNonExistence(timeout: 4))
        require(second)
        field.typeKey("1", modifierFlags: .command)
        require(first)
        field.typeKey("f", modifierFlags: .command)
        field.typeText("alice")
        XCTAssertTrue(second.waitForNonExistence(timeout: 4))
        tap(app.buttons["Clear search"])
        require(second)
        tap(field)
        field.typeKey("i", modifierFlags: .command)
        require(app.buttons[A11y.detailCopy])
        XCTAssertFalse(id(A11y.copiedToast, in: app).exists)
    }

    func testCopyShortcutUsesSelectedCardAndStopsWhenItLeavesTheFilter() {
        let selected = SeedAccount(name: sample.name, issuer: sample.issuer,
                                   secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", type: "hotp")
        let account = SeedAccount(name: "bob", issuer: "Beta", secret: sample.secret, favorite: true)
        let other = SeedAccount(name: "cara", issuer: "Gamma", secret: sample.secret, favorite: true)
        let app = openVault([selected, account, other])
        let field = id(A11y.dockSearch, in: app)
        focusForShortcuts(field, typing: "a")
        field.typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let toast = id(A11y.copiedToast, in: app)
        XCTAssertFalse(toast.exists)
        let first = id(A11y.code(selected.issuer, selected.name), in: app)
        tap(first)
        require(toast)
        XCTAssertTrue(toast.waitForNonExistence(timeout: 5))
        // Advancing changes the displayed code without updating the clipboard.
        // Only the shortcut can replace the original 755224 with 287082.
        XCTAssertEqual(first.value as? String, "7 5 5 2 2 4")
        tap(app.buttons[A11y.advanceHOTP])
        XCTAssertEqual(first.value as? String, "2 8 7 0 8 2")
        XCTAssertFalse(toast.exists)
        app.typeKey("c", modifierFlags: .command)
        require(toast)
        XCTAssertTrue(toast.waitForNonExistence(timeout: 5))
        tap(app.buttons[A11y.sidebarPinned])
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        require(app.otherElements[A11y.row(account.issuer, account.name)])
        require(app.otherElements[A11y.row(other.issuer, other.name)])
        app.typeKey("c", modifierFlags: .command)
        XCTAssertFalse(toast.exists)
        tap(app.buttons["Clear search"])
        assertSearchPaste("287082", in: app)
    }

    func testAccessibilityAuditOfWorkspaceAndInspector() throws {
        rotateForTest(.landscapeLeft)
        let app = openVault([sample])
        let row = app.otherElements[A11y.row(sample.issuer, sample.name)]
        require(row)
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .textClipped, .hitRegion])
        tap(row.buttons["Details"])
        require(app.buttons[A11y.detailCopy])
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .textClipped, .hitRegion])
    }

    func testSearchResetAndSettingsDismissal() {
        let app = openVault([sample])
        let field = id(A11y.dockSearch, in: app)
        let account = app.otherElements[A11y.row(sample.issuer, sample.name)]
        require(account)
        tap(field)
        field.typeText("nothing")
        tap(app.buttons[A11y.resetFilters])
        require(account)
        XCTAssertFalse(app.buttons["Clear search"].exists)
        settings(app)
        tapSwitch(A11y.prefsHide, in: app)
        checkSwitch(A11y.prefsHide, true, in: app)
        tap(app.buttons["Done"])
        let code = id(A11y.code(sample.issuer, sample.name), in: app)
        require(code)
        XCTAssertEqual(code.value as? String, "Hidden")
        tap(code)
        XCTAssertEqual((code.value as? String)?.filter(\.isNumber).count, 6)
        tap(code)
        require(id(A11y.copiedToast, in: app))
        capture("Workspace-Copied")
    }

    func testAddAndAdvanceHOTPInWorkspace() {
        let app = openVault()
        selectAddMethod(A11y.addSheetManual, in: app)
        typeSecure("counter", into: app.textFields[A11y.addName])
        typeSecure("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", into: app.textFields[A11y.addSecret])
        scrollAndTap(app.buttons["HOTP"], in: app)
        tap(app.buttons[A11y.addSubmit])
        let code = id(A11y.code("", "counter"), in: app)
        require(code)
        XCTAssertEqual(code.value as? String, "7 5 5 2 2 4")
        tap(app.buttons[A11y.advanceHOTP])
        XCTAssertEqual(code.value as? String, "2 8 7 0 8 2")
        XCTAssertFalse(id(A11y.liveCyclePill, in: app).exists)
    }

    /// Exercises the desktop SwiftUI branch on any CI host, independently of native Mac automation permissions.
    func testDesktopCardSelectionAndInspector() throws {
        rotateForTest(.landscapeLeft)
        let app = launchApp(seedPassword: password, accounts: [sample], biometrics: .success,
                            defaults: ["hideCodesUntilTap": true], dark: true, desktopLayout: true)
        let code = id(A11y.code(sample.issuer, sample.name), in: app)
        require(code, timeout: 12)
        XCTAssertEqual(code.value as? String, "Hidden")
        tap(code)
        XCTAssertEqual((code.value as? String)?.filter(\.isNumber).count, 6)
        tap(code)
        require(id(A11y.copiedToast, in: app))
        let row = app.otherElements[A11y.row(sample.issuer, sample.name)]
        tap(row.buttons["Details"])
        require(app.buttons[A11y.detailCopy])
        capture("Desktop-SwiftUI-Inspector")
        // Read both clocks from one accessibility snapshot so they cannot
        // cross a second boundary between two separate XCTest queries.
        func times(_ node: any XCUIElementSnapshot) -> [String] {
            if node.identifier == A11y.liveCyclePill, let value = node.value as? String { return [value] }
            return node.children.flatMap(times)
        }
        let values = times(try app.snapshot())
        XCTAssertEqual(values.count, 2)
        XCTAssertEqual(Set(values).count, 1, "The toolbar and inspector are showing different countdowns")
        XCTAssertEqual(id(A11y.detailCode, in: app).value as? String, "Hidden")
    }

    func testDesktopPreviewAndSelectionKeepTheCodeInPlace() {
        let account = SeedAccount(name: "alice", issuer: "", secret: sample.secret, period: 10)
        let app = launchApp(seedPassword: password, accounts: [account], biometrics: .success,
                            textSize: .extraExtraExtraLarge, desktopLayout: true)
        let card = app.otherElements[A11y.row("", "alice")]
        require(card, timeout: 12)
        let code = id(A11y.code("", "alice"), in: app)
        let timer = id(A11y.liveCyclePill, in: app)
        waitForPreview(false, timer: timer)
        let height = card.frame.height
        let position = code.frame
        XCTAssertFalse(card.buttons["Details"].exists)
        capture("Desktop-BeforePreview")
        waitForPreview(true, timer: timer)
        capture("Desktop-Preview")
        XCTAssertEqual(card.frame.height, height, accuracy: 1)
        XCTAssertEqual(code.frame.minY, position.minY, accuracy: 1)
        tap(code)
        let toast = id(A11y.copiedToast, in: app)
        require(toast)
        XCTAssertEqual(card.frame.height, height, accuracy: 1)
        XCTAssertTrue(toast.waitForNonExistence(timeout: 5))
        require(card.buttons["Details"])
        require(code)
        XCTAssertEqual(code.frame.maxX, position.maxX, accuracy: 1)
        XCTAssertEqual(code.frame.minY, position.minY, accuracy: 1)
        tap(card.buttons["Details"])
        require(app.buttons[A11y.detailCopy])
    }

    func testWorkspaceBackupReminderOpensSettingsAndReturnsToTheSameList() {
        let app = openVault([sample])
        let reminder = app.buttons[A11y.listBackup]
        tap(reminder)
        require(app.buttons[A11y.prefsExport])
        tap(app.buttons["Done"])
        require(reminder)
        tap(app.buttons[A11y.listBackupDismiss])
        XCTAssertTrue(reminder.waitForNonExistence(timeout: 4))
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
    }

    func testDesktopMixedCountdownAndHOTPButtonDoNotCopyTheRow() {
        rotateForTest(.landscapeLeft)
        let counter = SeedAccount(name: "counter", issuer: "", secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                                  type: "hotp", favorite: true)
        let fast = SeedAccount(name: "fast", issuer: "Time", secret: sample.secret, period: 4)
        let app = launchApp(seedPassword: password, accounts: [counter, fast, sample], biometrics: .success,
                            desktopLayout: true)
        let timers = app.descendants(matching: .any).matching(identifier: A11y.rowCountdown)
        require(timers.firstMatch, timeout: 12)
        XCTAssertEqual(timers.count, 2)
        XCTAssertFalse(id(A11y.liveCyclePill, in: app).exists)
        let code = id(A11y.code("", "counter"), in: app)
        XCTAssertEqual(code.value as? String, "7 5 5 2 2 4")
        tap(app.buttons[A11y.advanceHOTP])
        require(app.staticTexts["HOTP · #1"])
        XCTAssertEqual(code.value as? String, "2 8 7 0 8 2")
        XCTAssertFalse(id(A11y.copiedToast, in: app).exists)
        capture("Desktop-MixedPeriods")
        tap(app.buttons[A11y.sidebarPinned])
        require(code)
        XCTAssertEqual(timers.count, 0)
        XCTAssertFalse(id(A11y.code("Time", "fast"), in: app).exists)
    }

    func testLargeTypeCardsDoNotJumpWhenNextCodeAppearsOrCodeIsCopied() {
        var first = sample
        first.period = 10
        let second = SeedAccount(name: "bob", issuer: "Beta", secret: sample.secret, period: 10)
        let app = launchApp(seedPassword: password, accounts: [first, second], biometrics: .success,
                            textSize: .accessibilityExtraExtraExtraLarge)
        require(app.buttons[A11y.listBackupDismiss], timeout: 12)
        tap(app.buttons[A11y.listBackupDismiss])
        let card = app.otherElements[A11y.row(first.issuer, first.name)]
        let timer = id(A11y.liveCyclePill, in: app)
        require(card)
        require(timer)
        waitForPreview(false, timer: timer)
        let height = card.frame.height
        waitForPreview(true, timer: timer)
        XCTAssertEqual(card.frame.height, height, accuracy: 1)
        tap(id(A11y.code(first.issuer, first.name), in: app))
        require(app.descendants(matching: .any)[A11y.copiedToast].firstMatch)
        XCTAssertEqual(card.frame.height, height, accuracy: 1)
    }

    func testLargeTypeShortcutMenuForSettingsAddAndSearch() {
        let app = launchApp(seedPassword: password, accounts: [sample], biometrics: .success,
                            textSize: .accessibilityExtraLarge)
        tap(shortcut("Settings", key: "⌥⌘,", in: app))
        require(app.buttons[A11y.prefsTimeout])
        tap(app.buttons["Done"])
        tap(shortcut("Add", key: "⌘N", in: app))
        require(app.buttons[A11y.addSheetManual])
        tap(app.buttons["Close"])
        tap(shortcut("Search", key: "⌘F", in: app))
        let field = id(A11y.dockSearch, in: app)
        field.typeText("nothing")
        require(app.buttons[A11y.resetFilters])
        tap(app.buttons["Clear search"])
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
    }

    func testLargeTypeShortcutMenuCopiesAndInspectsTheOnlyAccount() {
        // Closing the system menu can take longer than the last second of
        // a TOTP. Verify the copied value independently of the clock.
        let account = SeedAccount(name: sample.name, issuer: sample.issuer,
                                  secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", type: "hotp")
        let app = launchApp(seedPassword: password, accounts: [account], biometrics: .success,
                            textSize: .accessibilityExtraLarge)
        let copy = shortcut("Copy", key: "⌘C", in: app)
        XCTAssertTrue(copy.isEnabled)
        tap(copy)
        require(id(A11y.copiedToast, in: app))
        tap(shortcut("Inspector", key: "⌘I", in: app))
        let detail = app.buttons[A11y.detailCopy]
        require(detail)
        require(app.staticTexts[account.issuer].firstMatch)
        XCTAssertEqual(id(A11y.detailCode, in: app).value as? String, "7 5 5 2 2 4")
        tap(app.buttons[A11y.toggleInspector])
        XCTAssertTrue(detail.waitForNonExistence(timeout: 5))
        assertSearchPaste("755224", in: app)
    }

    func testLargeTypeEmptyWorkspaceCannotCopyAndExplainsTheInspector() {
        let app = launchApp(seedPassword: password, biometrics: .success, textSize: .accessibilityExtraLarge)
        require(id(A11y.listEmpty, in: app), timeout: 12)
        let copy = shortcut("Copy", key: "⌘C", in: app)
        XCTAssertFalse(copy.isEnabled)
        tap(shortcutItem("Inspector", key: "⌘I", in: app))
        require(app.staticTexts["Select an account"])
        XCTAssertFalse(app.buttons[A11y.detailCopy].exists)
        XCTAssertFalse(id(A11y.copiedToast, in: app).exists)
    }

    private func shortcut(_ title: String, key: String, in app: XCUIApplication) -> XCUIElement {
        let menu = app.buttons["Keyboard shortcuts"].firstMatch
        require(menu, timeout: 12)
        tap(menu)
        return shortcutItem(title, key: key, in: app)
    }

    private func shortcutItem(_ title: String, key: String, in app: XCUIApplication) -> XCUIElement {
        let predicate = NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", title, key)
        let item = app.buttons.matching(predicate).firstMatch
        require(item)
        return item
    }

    func testLargeTypeEnglish() throws { try checkLargeType("en") }
    func testLargeTypeRussian() throws { try checkLargeType("ru") }

    private func checkLargeType(_ language: String) throws {
        let issuer = language == "ru" ? "Рабочая почта" : "Work mail"
        let prefix = "engineering.team.account."
        let names = [prefix + "alice", prefix + "bob"]
        let app = launchApp(seedPassword: "correct horse battery", accounts: names.map {
            SeedAccount(name: $0, issuer: issuer, secret: "JBSWY3DPEHPK3PXP", tags: ["Work"])
        }, biometrics: .success, language: language, textSize: .accessibilityExtraExtraExtraLarge)
        let first = app.otherElements[A11y.row(issuer, names[0])]
        let second = app.otherElements[A11y.row(issuer, names[1])]
        XCTAssertTrue(first.waitForExistence(timeout: 12))
        XCTAssertTrue(second.waitForExistence(timeout: 4))
        capture("LargeType-" + language)
        XCTAssertLessThanOrEqual(first.frame.maxY, second.frame.minY)
        XCTAssertGreaterThan(app.buttons[A11y.sidebarAll].frame.height, 38)
        XCTAssertTrue(app.staticTexts[names[0]].exists)
        XCTAssertTrue(app.staticTexts[names[1]].exists)
    }

    func testIPadSplitViewSidebarNavigation() throws {
        let app = openVault([
            SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP", favorite: true, tags: ["Work"]),
            SeedAccount(name: "bob", issuer: "Mail", secret: "JBSWY3DPEHPK3PXP", tags: ["Personal"])
        ])
        XCTAssertTrue(app.buttons[A11y.sidebarAll].waitForExistence(timeout: 5))
        app.buttons[A11y.sidebarPinned].tap()
        XCTAssertTrue(app.otherElements[A11y.row("GitHub", "alice")].waitForExistence(timeout: 3))
        XCTAssertFalse(app.otherElements[A11y.row("Mail", "bob")].exists)

        app.buttons[A11y.sidebarTag("Personal")].tap()
        XCTAssertTrue(app.otherElements[A11y.row("Mail", "bob")].waitForExistence(timeout: 3))
        XCTAssertFalse(app.otherElements[A11y.row("GitHub", "alice")].exists)

        app.buttons[A11y.sidebarAll].tap()
        app.buttons[A11y.toggleInspector].tap()
        XCTAssertTrue(app.buttons[A11y.detailCopy].waitForExistence(timeout: 5))
    }

}
#endif
