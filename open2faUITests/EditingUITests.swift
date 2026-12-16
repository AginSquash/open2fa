#if !targetEnvironment(macCatalyst)
import XCTest

@MainActor
final class EditingUITests: VaultUITestCase {
    func testInspectorDraftCanBeSavedAfterReturningToPortrait() async throws {
        let app = openVault([sample])
        rotateForTest(.landscapeLeft)
        require(app.buttons[A11y.sidebarPinned])
        let row = app.otherElements[A11y.row(sample.issuer, sample.name)]
        tap(row.buttons["Details"])
        tap(app.buttons[A11y.detailEdit])
        let field = app.textFields[A11y.editName]
        require(field)
        deleteText(in: field, count: sample.name.count)
        typeSecure("Draft", into: field)
        XCTAssertEqual(field.value as? String, "Draft")
        try await checkFieldAfterRotation(field, in: app)
        XCUIDevice.shared.orientation = .portrait
        try await checkFieldAfterRotation(field, in: app, portrait: true)
        XCTAssertEqual(field.value as? String, "Draft")
        // Type without refocusing. Rotation must preserve the insertion point.
        app.typeText("ed")
        XCTAssertEqual(field.value as? String, "Drafted")
        XCTAssertGreaterThan(app.frame.height, app.frame.width)
        XCTAssertLessThanOrEqual(field.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        capture("Inspector-Edit-Portrait")
        tap(app.buttons[A11y.editSave])
        require(app.buttons[A11y.code(sample.issuer, "Drafted")])
        XCTAssertFalse(row.exists)
        capture("Inspector-Edit-Saved")
    }

    func testCancellingLandscapeEditRestoresTheSelectedInspector() {
        let other = SeedAccount(name: "bob", issuer: "Beta", secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", type: "hotp")
        let app = openVault([sample, other])
        rotateForTest(.landscapeLeft)
        require(app.buttons[A11y.sidebarPinned])
        let card = app.otherElements[A11y.row(other.issuer, other.name)]
        tap(card.buttons["Details"])
        let edit = app.buttons[A11y.detailEdit]
        tap(edit)
        let field = app.textFields[A11y.editName]
        require(field)
        XCTAssertEqual(field.value as? String, other.name)
        deleteText(in: field, count: other.name.count)
        typeSecure("Draft", into: field)
        tap(app.buttons["Cancel"])
        require(edit)
        let code = id(A11y.detailCode, in: app)
        require(code)
        XCTAssertEqual(code.value as? String, "7 5 5 2 2 4")
        let shortcuts = app.buttons["Keyboard shortcuts"].firstMatch
        require(shortcuts)
        let inspector = app.buttons[A11y.toggleInspector]
        XCTAssertGreaterThanOrEqual(shortcuts.frame.height, 44)
        XCTAssertLessThanOrEqual(inspector.frame.maxX, shortcuts.frame.minX)
        XCTAssertLessThanOrEqual(shortcuts.frame.maxY, id(A11y.dockSearch, in: app).frame.minY)
        XCTAssertLessThanOrEqual(shortcuts.frame.maxX, app.buttons[A11y.listPreferences].frame.minX)
        capture("Inspector-After-Cancel")
        tap(edit)
        require(field)
        XCTAssertEqual(field.value as? String, other.name)
        tap(app.buttons["Cancel"])
        require(edit)
        tap(shortcuts)
        let command = NSPredicate(format: "label BEGINSWITH 'Inspector' AND label CONTAINS '⌘I'")
        tap(app.buttons.matching(command).firstMatch)
        XCTAssertTrue(edit.waitForNonExistence(timeout: 4))
        require(card)
    }

    func testAddAboveInspectorSurvivesRotationAndReturnsToThePhoneList() {
        let app = openVault([sample])
        rotateForTest(.landscapeLeft)
        require(app.buttons[A11y.sidebarPinned])
        tap(app.otherElements[A11y.row(sample.issuer, sample.name)].buttons["Details"])
        require(app.buttons[A11y.detailEdit])
        tap(app.buttons[A11y.listAdd])
        require(app.buttons[A11y.addSheetManual])
        XCUIDevice.shared.orientation = .portrait
        tap(app.buttons[A11y.addSheetManual])
        require(app.textFields[A11y.addSecret])
        goBack(app)
        tap(app.buttons["Close"])
        require(app.buttons[A11y.code(sample.issuer, sample.name)])
        XCTAssertFalse(app.buttons[A11y.detailEdit].exists)
        XCTAssertFalse(app.buttons[A11y.sidebarPinned].exists)
    }

    func testLandscapeBackFromDetailReturnsToTheWorkspace() {
        let app = openVault([sample])
        details(sample, in: app)
        rotateForTest(.landscapeRight)
        require(app.buttons[A11y.detailEdit])
        goBack(app)
        require(app.buttons[A11y.sidebarPinned])
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons[A11y.sidebarPinned].waitForNonExistence(timeout: 5))
        require(app.buttons[A11y.code(sample.issuer, sample.name)])
    }

    func testCompactFindShortcutReturnsToAnExistingSearch() async throws {
        let other = SeedAccount(name: "bob", issuer: "Beta", secret: sample.secret)
        let app = openVault([sample, other])
        let search = id(A11y.dockSearch, in: app)
        let second = app.otherElements[A11y.row(other.issuer, other.name)]
        require(second)
        focusForShortcuts(search)
        search.typeText("ali\n")
        XCTAssertTrue(second.waitForNonExistence(timeout: 4))
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        let restingY = search.frame.minY
        app.typeKey("f", modifierFlags: .command)
        // On iOS 27 XCTest sees a keyboard before it slides onto the screen.
        // Wait for the dock to move above it and finish its transition.
        var previousY: CGFloat?
        let settled = try await waitUntil(timeout: .seconds(5)) {
            guard keyboard.exists, keyboard.frame.height > 0 else { return false }
            let frame = search.frame
            defer { previousY = frame.minY }
            return frame.minY == previousY && frame.maxY < restingY && frame.maxY <= keyboard.frame.minY
        }
        XCTAssertTrue(settled)
        search.typeText("ce")
        XCTAssertEqual(search.value as? String, "alice")
        let clear = app.buttons["Clear search"]
        require(clear)
        XCTAssertLessThanOrEqual(clear.frame.maxY, keyboard.frame.minY)
        capture("Search-Refocused")
        tap(clear)
        require(second)
        XCTAssertFalse(clear.exists)
    }

    func testCompactPreferencesShortcutPreservesTagFilterWhileSearchHasFocus() {
        var tagged = sample
        tagged.tags = ["Work"]
        let other = SeedAccount(name: "bob", issuer: "Beta", secret: sample.secret)
        let app = openVault([tagged, other])
        let field = id(A11y.dockSearch, in: app)
        let first = app.otherElements[A11y.row(tagged.issuer, tagged.name)]
        let second = app.otherElements[A11y.row(other.issuer, other.name)]
        require(second)
        tap(app.buttons[A11y.filterPill("Work")])
        XCTAssertTrue(second.waitForNonExistence(timeout: 5))
        focusForShortcuts(field)
        field.typeKey(",", modifierFlags: [.command, .alternate])
        require(app.buttons[A11y.prefsTimeout])
        app.typeKey("f", modifierFlags: .command)
        goBack(app)
        require(first)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertFalse(second.exists)
        tap(app.buttons[A11y.filterAll])
        require(second)
    }

    func testCompactSearchShortcutLeavesTheCaretInTheOpenForm() {
        let app = openVault([sample])
        let field = id(A11y.dockSearch, in: app)
        focusForShortcuts(field, typing: "a")
        app.typeKey("n", modifierFlags: .command)
        tap(app.buttons[A11y.addSheetManual])
        let name = app.textFields[A11y.addName]
        typeSecure("Draft", into: name)
        app.typeKey("f", modifierFlags: .command)
        app.typeKey(",", modifierFlags: [.command, .alternate])
        // Continue at the insertion point without tapping back into the field.
        app.typeText("23")
        XCTAssertEqual(name.value as? String, "Draft23")
        goBack(app)
        tap(app.buttons["Close"])
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
        XCTAssertEqual(field.value as? String, "a")
        XCTAssertFalse(app.buttons[A11y.prefsTimeout].exists)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
    }

    func testCompactKeyboardLockFromAddSheetRequiresExplicitUnlock() {
        let app = openVault([sample])
        let field = id(A11y.dockSearch, in: app)
        focusForShortcuts(field)
        field.typeKey("n", modifierFlags: .command)
        tap(app.buttons[A11y.addSheetManual])
        let name = app.textFields[A11y.addName]
        // Keep typing and the lock shortcut on the same hardware keyboard.
        tap(name)
        name.typeKey("2", modifierFlags: [])
        name.typeKey("3", modifierFlags: [])
        XCTAssertEqual(name.value as? String, "23")
        app.typeKey("l", modifierFlags: .command)
        let retry = app.buttons[A11y.loginBiometricRetry]
        require(retry)
        XCTAssertFalse(name.exists)
        XCTAssertFalse(app.otherElements[A11y.row(sample.issuer, sample.name)].exists)
        tap(retry)
        require(app.otherElements[A11y.row(sample.issuer, sample.name)], timeout: 12)
        XCTAssertFalse(name.exists)
        XCTAssertFalse(app.otherElements[A11y.row("", "23")].exists)
    }

    func testExhaustedCounterInDetailsKeepsTheLastCode() throws {
        let account = SeedAccount(name: "max", issuer: "Bank", secret: sample.secret, type: "hotp", counter: .max)
        let app = openVault([account])
        let rowCode = app.buttons[A11y.code("Bank", "max")]
        let original = try XCTUnwrap(rowCode.value as? String)
        XCTAssertEqual(original.filter(\.isNumber).count, 6)
        details(account, in: app)
        tap(app.buttons[A11y.detailNextHOTP])
        require(app.alerts["Error"].staticTexts["The HOTP counter has reached its limit. There is no next code."])
        dismissAlert(button: "OK", in: app)
        XCTAssertEqual(id(A11y.detailCode, in: app).value as? String, original)
        goBack(app)
        require(rowCode)
        XCTAssertEqual(rowCode.value as? String, original)
    }

    func testReorderAccountsAndKeepOrderAfterRelock() {
        let accounts = ["first", "second", "third"].map {
            SeedAccount(name: $0, issuer: "Mail", secret: sample.secret)
        }
        let app = launchApp(seedPassword: password, accounts: accounts, lockTimeout: 0)
        enterPassword(password, in: app)
        func row(_ name: String) -> XCUIElement { app.otherElements[A11y.row("Mail", name)] }
        let first = row("first")
        let second = row("second")
        let third = row("third")
        require(third, timeout: 12)
        XCTAssertLessThan(first.frame.midY, second.frame.midY)
        XCTAssertLessThan(second.frame.midY, third.frame.midY)
        let start = third.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.5))
        let end = first.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.25))
        start.press(forDuration: 0.6, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertLessThan(third.frame.midY, first.frame.midY)
        leaveAndReturn(app)
        enterPassword(password, in: app)
        require(first, timeout: 12)
        XCTAssertLessThan(third.frame.midY, first.frame.midY)
        XCTAssertLessThan(first.frame.midY, second.frame.midY)
    }

    func testRenamingIssuerUpdatesSearchAndDetailWithoutChangingCode() {
        var account = sample
        account.type = "hotp"
        let app = openVault([account])
        let original = app.buttons[A11y.code(sample.issuer, sample.name)].value as? String
        XCTAssertEqual(original?.filter(\.isNumber).count, 6)
        details(account, in: app)
        tap(app.buttons[A11y.detailEdit])
        let issuer = app.textFields[A11y.editIssuer]
        require(issuer)
        deleteText(in: issuer, count: sample.issuer.count)
        typeSecure("New Bank", into: issuer)
        tap(app.buttons[A11y.editSave])
        require(app.staticTexts["New Bank"].firstMatch)
        goBack(app)
        let code = app.buttons[A11y.code("New Bank", sample.name)]
        require(code)
        XCTAssertEqual(code.value as? String, original)
        XCTAssertFalse(app.otherElements[A11y.row(sample.issuer, sample.name)].exists)
        let search = id(A11y.dockSearch, in: app)
        tap(search)
        search.typeText("new bank")
        require(code)
        tap(app.buttons["Clear search"])
        search.typeText("Alpha")
        require(app.buttons[A11y.resetFilters])
        XCTAssertFalse(code.exists)
    }

    func testIconSearchSelectionPinTagsAndAutomaticReset() {
        var account = sample
        account.tags = ["Work", "Home"]
        let app = openVault([account])
        details(account, in: app)
        let edit = app.buttons[A11y.detailEdit]
        tap(edit)
        let picker = app.buttons[A11y.editPickIcon]
        tap(picker)
        let auto = app.buttons[A11y.iconAutomatic]
        require(auto)
        XCTAssertTrue(auto.isSelected)
        let search = app.searchFields.firstMatch
        tap(search)
        search.typeText("bitbucket")
        let github = app.buttons[A11y.icon("github")]
        require(github)
        XCTAssertFalse(app.buttons[A11y.icon("google")].exists)
        tap(github)
        require(picker)
        tap(app.buttons["Remove Work"])
        tapSwitch(A11y.editFavorite, in: app)
        tap(app.buttons[A11y.editSave])
        require(edit)
        XCTAssertEqual(app.buttons[A11y.detailPin].label, "Unfavorite")
        require(app.staticTexts["Home"])
        XCTAssertFalse(app.staticTexts["Work"].exists)
        tap(edit)
        tap(picker)
        require(github)
        XCTAssertTrue(github.isSelected)
        XCTAssertFalse(auto.isSelected)
        tap(auto)
        tap(app.buttons[A11y.editSave])
        tap(edit)
        tap(picker)
        require(auto)
        XCTAssertTrue(auto.isSelected)
        tap(app.buttons["Done"])
        tap(app.buttons["Cancel"])
        require(edit)
    }

    func testEditorRejectsBlankNameAndCancelDiscardsDraft() {
        let app = openVault([sample])
        details(sample, in: app)
        tap(app.buttons[A11y.detailEdit])
        let field = app.textFields[A11y.editName]
        require(field)
        deleteText(in: field, count: sample.name.count)
        tap(app.buttons[A11y.editSave])
        require(app.alerts.firstMatch.staticTexts["Name cannot be empty"])
        dismissAlert(button: "OK", in: app)
        typeSecure("Draft", into: field)
        tap(app.buttons["Cancel"])
        require(app.staticTexts[sample.name])
        XCTAssertFalse(app.staticTexts["Draft"].exists)
        goBack(app)
        require(app.otherElements[A11y.row(sample.issuer, sample.name)])
    }

    func testDeletingFromEditorReturnsToListInsteadOfMissingAccount() async throws {
        let app = openVault([sample])
        details(sample, in: app)
        tap(app.buttons[A11y.detailEdit])
        let delete = app.buttons[A11y.editDelete]
        scrollAndTap(delete, in: app)
        dismissAlert(button: "Cancel", in: app)
        tap(delete)
        dismissAlert(button: "Delete", in: app)
        try await checkReturnAfterDeletion(app)
        XCTAssertFalse(app.otherElements[A11y.row(sample.issuer, sample.name)].exists)
    }

    func testChangeParametersAndSwitchToSteamAndBack() {
        let app = openVault([sample])
        details(sample, in: app)
        let edit = app.buttons[A11y.detailEdit]
        tap(edit)
        let parameters = app.buttons["OTP Parameters"]
        scrollAndTap(parameters, in: app)
        scrollAndTap(app.buttons["7"], in: app)
        scrollAndTap(app.buttons[A11y.editPeriod + "-Decrement"], in: app)
        tap(app.buttons[A11y.editSave])
        require(app.staticTexts["TOTP · SHA1 · 7 digits · 29 s"])
        tap(edit)
        scrollAndTap(parameters, in: app)
        tapSwitch(A11y.addSteam, in: app)
        XCTAssertFalse(app.buttons["7"].exists)
        tap(app.buttons[A11y.editSave])
        require(app.staticTexts["Steam Guard · 30 s"])
        XCTAssertEqual((id(A11y.detailCode, in: app).value as? String)?.filter { !$0.isWhitespace }.count, 5)
        tap(edit)
        scrollAndTap(parameters, in: app)
        tapSwitch(A11y.addSteam, in: app)
        require(app.buttons["7"])
        tap(app.buttons[A11y.editSave])
        require(app.staticTexts["TOTP · SHA1 · 7 digits · 29 s"])
        XCTAssertEqual((id(A11y.detailCode, in: app).value as? String)?.filter(\.isNumber).count, 7)
    }

    func testImportedFiveCharacterSteamAccountCanBecomeNumeric() {
        let uri = "otpauth://totp/Steam:alice?secret=JBSWY3DPEHPK3PXP&issuer=Steam&digits=5"
        let app = openVault(clipboard: uri)
        selectAddMethod(A11y.addSheetClipboard, in: app)
        scrollAndTap(app.buttons[A11y.addSave], in: app)
        details(SeedAccount(name: "alice", issuer: "Steam", secret: sample.secret), in: app)
        require(app.staticTexts["Steam Guard · 30 s"])
        scrollAndTap(app.buttons[A11y.detailRevealSecret], in: app)
        require(app.staticTexts["Use an Open2FA backup to export Steam Guard accounts."])
        XCTAssertFalse(id(A11y.transferQR, in: app).exists)
        tap(app.buttons[A11y.transferClose])
        tap(app.buttons[A11y.detailEdit])
        scrollAndTap(app.buttons["OTP Parameters"], in: app)
        tapSwitch(A11y.addSteam, in: app)
        require(app.buttons["6"])
        tap(app.buttons[A11y.editSave])
        require(app.staticTexts["TOTP · SHA1 · 6 digits · 30 s"])
        XCTAssertEqual((id(A11y.detailCode, in: app).value as? String)?.filter(\.isNumber).count, 6)
    }

    func testPreviewDoesNotMoveTheDetailCopyButtonUnderTheFinger() throws {
        var account = sample
        account.period = 10
        let app = openVault([account])
        details(account, in: app)
        let timer = id(A11y.liveCyclePill, in: app)
        let copy = app.buttons[A11y.detailCopy]
        require(timer)
        let next = app.staticTexts[A11y.codeNext]
        waitForPreview(false, timer: timer)
        XCTAssertFalse(next.exists)
        let position = copy.frame
        capture("Detail-BeforePreview")
        waitForPreview(true, timer: timer)
        require(next)
        XCTAssertEqual(next.label, "Next code")
        let predicted = try XCTUnwrap(next.value as? String)
        XCTAssertEqual(predicted.filter(\.isNumber).count, 6)
        capture("Detail-Preview")
        XCTAssertEqual(copy.frame, position)
        tap(copy)
        XCTAssertEqual(copy.value as? String, "Copied")
        XCTAssertTrue(next.waitForNonExistence(timeout: 6))
        XCTAssertEqual(app.buttons[A11y.detailCode].value as? String, predicted)
    }

    func testMaskedDetailNeverExposesTheNextCodeBeforeReveal() {
        var account = sample
        account.period = 10
        let app = launchApp(seedPassword: password, accounts: [account], biometrics: .success,
                            defaults: ["hideCodesUntilTap": true])
        details(account, in: app)
        let timer = id(A11y.liveCyclePill, in: app)
        let next = app.staticTexts[A11y.codeNext]
        let code = app.buttons[A11y.detailCode]
        require(timer)
        waitForPreview(true, timer: timer)
        XCTAssertEqual(code.value as? String, "Hidden")
        XCTAssertFalse(next.exists)
        tap(app.buttons[A11y.detailCopy])
        waitForPreview(true, timer: timer)
        XCTAssertEqual((code.value as? String)?.filter(\.isNumber).count, 6)
        XCTAssertEqual((next.value as? String)?.filter(\.isNumber).count, 6)
        goBack(app)
        require(app.buttons[A11y.code(sample.issuer, sample.name)])
        XCTAssertEqual(app.buttons[A11y.code(sample.issuer, sample.name)].value as? String, "Hidden")
    }

    func testDetailCopyShortcutAndMaskedReturn() {
        var account = sample
        account.type = "hotp"
        let app = launchApp(seedPassword: password, accounts: [account], biometrics: .success,
                            defaults: ["hideCodesUntilTap": true])
        details(account, in: app)
        let code = id(A11y.detailCode, in: app)
        XCTAssertEqual(code.value as? String, "Hidden")
        tap(app.buttons[A11y.detailCopy])
        XCTAssertEqual((code.value as? String)?.filter(\.isNumber).count, 6)
        tap(app.buttons[A11y.detailCopy])
        let copy = app.buttons[A11y.detailCopy]
        XCTAssertEqual(copy.value as? String, "Copied")
        tap(copy)
        XCTAssertEqual(copy.value as? String, "Copied")
        let reset = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", "Copied"), object: copy)
        wait(for: [reset], timeout: 4)
        let shortcut = app.buttons[A11y.detailShortcutsID]
        scrollTo(shortcut, in: app)
        let original = shortcut.label
        tap(shortcut)
        XCTAssertTrue(shortcut.label.contains("Copied"))
        XCTAssertTrue(shortcut.wait(for: \.label, toEqual: original, timeout: 4))
        goBack(app)
        let rowCode = app.buttons[A11y.code(sample.issuer, sample.name)]
        require(rowCode)
        XCTAssertEqual(rowCode.value as? String, "Hidden")
        details(account, in: app)
        XCTAssertEqual(code.value as? String, "Hidden")
    }
}
#endif
