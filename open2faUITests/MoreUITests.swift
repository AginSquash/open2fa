import XCTest

@MainActor
final class MoreUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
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
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        let pinned = app.buttons[A11y.sidebarPinned]
        guard pinned.waitForExistence(timeout: 10) else { throw XCTSkip("No regular size class in landscape") }
        pinned.tap()
        let reset = app.buttons[A11y.resetFilters]
        XCTAssertTrue(reset.waitForExistence(timeout: 4))
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(pinned.waitForNonExistence(timeout: 4))
        XCTAssertTrue(reset.waitForExistence(timeout: 4))
        reset.tap()
        XCTAssertTrue(app.otherElements[A11y.row("Alpha", "alice")].waitForExistence(timeout: 4))
    }

    func testMixedPeriodsShowPerCardTimersAndFilterByType() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires iPad sidebar") }
        let app = launchApp(seedPassword: "correct horse battery", accounts: [
            SeedAccount(name: "short", issuer: "Alpha", secret: "JBSWY3DPEHPK3PXP"),
            SeedAccount(name: "long", issuer: "Beta", secret: "JBSWY3DPEHPK3PXP", tags: ["Slow"], period: 60),
            SeedAccount(name: "counter", issuer: "Gamma", secret: "JBSWY3DPEHPK3PXP", type: "hotp", tags: ["Counter"])
        ], biometrics: .success)
        let timers = app.descendants(matching: .any).matching(identifier: A11y.rowCountdown)
        XCTAssertTrue(timers.firstMatch.waitForExistence(timeout: 12))
        XCTAssertEqual(timers.count, 2)
        XCTAssertFalse(id(A11y.liveCyclePill, in: app).exists)
        capture("Mixed")
        app.buttons[A11y.sidebarTag("Slow")].tap()
        XCTAssertTrue(id(A11y.liveCyclePill, in: app).waitForExistence(timeout: 4))
        XCTAssertEqual(timers.count, 0)
        app.buttons[A11y.sidebarTag("Counter")].tap()
        XCTAssertFalse(id(A11y.liveCyclePill, in: app).exists)
        XCTAssertEqual(timers.count, 0)
    }

    func testInspectorMasksReplacementAccount() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires iPad inspector") }
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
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

    func testLargeTypeEnglish() throws { try checkLargeType("en") }
    func testLargeTypeRussian() throws { try checkLargeType("ru") }

    private func checkLargeType(_ language: String) throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires iPad grid") }
        let issuer = language == "ru" ? "Рабочая почта" : "Work mail"
        let prefix = "engineering.team.account."
        let names = [prefix + "alice", prefix + "bob"]
        let app = launchApp(seedPassword: "correct horse battery", accounts: names.map {
            SeedAccount(name: $0, issuer: issuer, secret: "JBSWY3DPEHPK3PXP", tags: ["Work"])
        }, biometrics: .success, language: language, accessibilitySize: true)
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
        Thread.sleep(forTimeInterval: 3)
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
        let app = unlocked()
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
        let row = id(A11y.row("GitHub", "alice"), in: app)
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
        let app = unlocked(accounts: [SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")])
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
        let app = unlocked(accounts: [SeedAccount(name: "counter", issuer: "Test", secret: "JBSWY3DPEHPK3PXP",
                                                  type: "hotp", counter: .max)])
        let row = id(A11y.row("Test", "counter"), in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1)
        id(A11y.menuNext, in: app).tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(row.exists)
    }

    func testU9CopyAndU10Hide() {
        let app = unlocked(accounts: [SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP",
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
        let paste = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Paste'")).firstMatch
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

    func testU13Export() {
        let app = unlocked(accounts: [SeedAccount(name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")])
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
        saveToLocalFiles(in: app, name: "Open2FA-Export-" + UUID().uuidString)
        XCTAssertTrue(app.alerts["Exported!"].waitForExistence(timeout: 10))
    }

    func testSelectTwoFASBackupInFiles() {
        let fixture = UUID()
        let app = launchApp(seedPassword: "correct horse battery", twoFASFixture: fixture)
        saveToLocalFiles(in: app)
        let local = app.descendants(matching: .any)["On My iPhone"].firstMatch

        unlock(app)
        id(A11y.listPreferences, in: app).tap()
        id(A11y.prefsImport, in: app).tap()
        id(A11y.importSubmit, in: app).tap()

        let name = "Open2FATest-" + fixture.uuidString
        let file = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        if !file.waitForExistence(timeout: 3) {
            let browse = app.buttons["Browse"].firstMatch
            if browse.exists { browse.tap() }
            if local.waitForExistence(timeout: 3) { local.tap() }
        }
        XCTAssertTrue(file.waitForExistence(timeout: 10))
        file.tap()
        let confirm = app.buttons[A11y.importConfirm]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["UI fixture (Picker account)"].exists)
        confirm.tap()
        dismissAlert(button: "OK", in: app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(id(A11y.row("UI fixture", "Picker account"), in: app).waitForExistence(timeout: 10))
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

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Mail")
        XCTAssertTrue(app.otherElements[A11y.row("Mail", "bob")].waitForExistence(timeout: 3))
        XCTAssertFalse(app.otherElements[A11y.row("GitHub", "alice")].exists)

        let clear = app.buttons["Clear search"]
        if clear.exists { clear.tap() }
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
        let app = unlocked(accounts: [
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

    func testTransferQRAfterReauth() {
        let app = unlocked(accounts: [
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
    }

    func testIPadSplitViewSidebarNavigation() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Split workspace sidebar test runs on iPad")
        }
        let app = unlocked(accounts: [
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

    private func unlocked(accounts: [SeedAccount] = [], cloud: CloudMode = .off) -> XCUIApplication {
        let app = launchApp(seedPassword: "correct horse battery", accounts: accounts, cloud: cloud)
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

    private func saveToLocalFiles(in app: XCUIApplication, name: String? = nil) {
        let save = app.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 20))
        if !app.navigationBars["On My iPhone"].exists {
            let local = app.descendants(matching: .any)["On My iPhone"].firstMatch
            if !local.exists { app.navigationBars.buttons.element(boundBy: 0).tap() }
            XCTAssertTrue(local.waitForExistence(timeout: 5))
            local.tap()
        }
        let filename = app.textFields.firstMatch
        if let name, filename.exists, filename.isHittable {
            filename.tap()
            filename.typeKey("a", modifierFlags: .command)
            filename.typeText(name)
        }
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        save.tap()
        if name != nil {
            let keepBoth = app.buttons["Keep Both"]
            if keepBoth.waitForExistence(timeout: 5) { keepBoth.tap() }
        }
    }

    private func leaveAndReturn(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        let background = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.state == .runningBackground || app.state == .runningBackgroundSuspended
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [background], timeout: 10), .completed)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
    }
}
