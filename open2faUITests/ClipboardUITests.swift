#if targetEnvironment(simulator)
import XCTest

/// Exercise the system edit menu on a disposable device. Test imports use
/// their own pasteboard, so they cannot affect the observed clipboard lifetime.
@MainActor
final class ClipboardUITests: VaultUITestCase {
    func testCopyInsideSearchLeavesTheSelectedTextOnTheClipboard() {
        let app = openVault([sample])
        let search = id(A11y.dockSearch, in: app)
        focusForShortcuts(search, typing: sample.name)
        search.typeKey("a", modifierFlags: .command)
        search.typeKey("c", modifierFlags: .command)
        XCTAssertEqual(search.value as? String, sample.name)
        XCTAssertFalse(id(A11y.copiedToast, in: app).exists)
        tap(app.buttons["Clear search"])
        verifyPaste(sample.name, in: app)
    }

    func testKeyboardCopyWithoutSearchFocusUsesTheSingleVisibleCode() {
        let account = SeedAccount(name: sample.name, issuer: sample.issuer, secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                                  type: "hotp", counter: 3, tags: ["Work"])
        let other = SeedAccount(name: "bob", issuer: "Beta", secret: sample.secret)
        let app = openVault([account, other])
        let code = app.buttons[A11y.code(account.issuer, account.name)]
        let toast = id(A11y.copiedToast, in: app)
        let search = id(A11y.dockSearch, in: app)
        require(code)
        XCTAssertEqual(code.value as? String, "9 6 9 4 2 9")
        focusForShortcuts(search)
        search.typeText("a\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        require(app.otherElements[A11y.row(other.issuer, other.name)])
        require(code)
        app.typeKey("c", modifierFlags: .command)
        XCTAssertFalse(toast.exists)
        tap(app.buttons[A11y.filterPill("Work")])
        XCTAssertTrue(app.otherElements[A11y.row(other.issuer, other.name)].waitForNonExistence(timeout: 4))
        app.typeKey("c", modifierFlags: .command)
        require(toast)
        tap(app.buttons["Clear search"])
        verifyPaste("969429", in: app)
        XCTAssertEqual(code.value as? String, "9 6 9 4 2 9")
    }

    func testTimeBasedCopyExpiresWhenTheDisplayedCodeChanges() throws {
        var account = sample
        account.period = 15
        let app = openVault([account])
        let code = app.buttons[A11y.code(sample.issuer, sample.name)]
        let timer = id(A11y.liveCyclePill, in: app)
        require(code)
        // Leave enough of the real time step for the keyboard and the system edit menu.
        let start = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value MATCHES '^1[2-5] s$'"), object: timer)
        XCTAssertEqual(XCTWaiter.wait(for: [start], timeout: 18), .completed)
        let oldCode = try XCTUnwrap(code.value as? String)
        let digits = oldCode.filter(\.isNumber)
        XCTAssertEqual(digits.count, 6)
        tap(code)
        verifyPaste(digits, in: app)
        require(code)
        let next = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", oldCode), object: code)
        XCTAssertEqual(XCTWaiter.wait(for: [next], timeout: 18), .completed)
        verifyExpired(in: app)
    }

    func testCounterCopyExpiresAfterThirtySecondsWithoutAdvancingTheAccount() async throws {
        let account = SeedAccount(name: sample.name, issuer: sample.issuer, secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                                  type: "hotp", counter: 1)
        let app = openVault([account])
        let code = app.buttons[A11y.code(account.issuer, account.name)]
        tap(code)
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        verifyPaste("287082", in: app)
        try await checkLifetime(until: deadline, in: app)
        XCTAssertEqual(code.value as? String, "2 8 7 0 8 2")
    }

    func testRepeatedKeyCopyGivesFeedbackAndClearsAfterOneMinute() async throws {
        let app = openVault([sample])
        details(sample, in: app)
        scrollAndTap(app.buttons[A11y.detailRevealSecret], in: app)
        let copy = app.buttons[A11y.transferCopySecret]
        scrollAndTap(copy, in: app)
        XCTAssertEqual(copy.value as? String, "Copied")
        let position = copy.frame
        XCTAssertGreaterThanOrEqual(position.width, 44)
        XCTAssertGreaterThanOrEqual(position.height, 44)
        tap(copy)
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        XCTAssertEqual(copy.value as? String, "Copied")
        let reset = try await waitUntil(timeout: .seconds(4)) { copy.value as? String != "Copied" }
        XCTAssertTrue(reset)
        XCTAssertEqual(copy.frame, position)
        tap(app.buttons[A11y.transferClose])
        XCTAssertTrue(copy.waitForNonExistence(timeout: 4))
        goBack(app)
        verifyPaste(sample.secret, in: app)
        try await checkLifetime(until: deadline, in: app)
    }

    private func verifyPaste(_ text: String, in app: XCUIApplication) {
        assertSearchPaste(text, in: app)
        tap(app.buttons["Clear search"])
        id(A11y.dockSearch, in: app).typeText(sample.issuer)
    }

    private func checkLifetime(until deadline: ContinuousClock.Instant, in app: XCUIApplication) async throws {
        // Pasteboard deadlines use real system time. Check both sides of the
        // deadline to catch a premature expiration as well as a missing one.
        let clock = ContinuousClock()
        try await clock.sleep(until: deadline.advanced(by: .seconds(-8)))
        let search = id(A11y.dockSearch, in: app)
        search.press(forDuration: 0.8)
        let paste = pasteItem(in: app)
        require(paste)
        tap(search)
        XCTAssertTrue(paste.waitForNonExistence(timeout: 4))
        try await clock.sleep(until: deadline.advanced(by: .seconds(1)))
        verifyExpired(in: app)
    }

    private func verifyExpired(in app: XCUIApplication) {
        id(A11y.dockSearch, in: app).press(forDuration: 0.8)
        // An absent Paste only counts when the edit menu actually opened.
        require(app.menuItems.matching(NSPredicate(format: "label IN %@", ["Select", "Select All"])).firstMatch)
        XCTAssertFalse(pasteItem(in: app).exists)
    }
}
#endif
