#if !targetEnvironment(macCatalyst)
import CoreImage
import XCTest

@MainActor
class VaultUITestCase: XCTestCase {
    let password = "correct horse battery"
    let sample = SeedAccount(name: "alice", issuer: "Alpha", secret: "JBSWY3DPEHPK3PXP")

    override func setUp() {
        continueAfterFailure = false
    }

    /// Use the real login flow in authentication tests, and the stubbed quick unlock
    /// elsewhere. Each launch creates an independent vault.
    func openVault(_ accounts: [SeedAccount] = [], cloud: CloudMode = .off,
                   clipboard: String? = nil, camera: String? = nil,
                   photo: String? = nil, photoRead: PhotoRead? = nil) -> XCUIApplication {
        let app = launchApp(seedPassword: password, accounts: accounts, biometrics: .success,
                            cloud: cloud, clipboard: clipboard, camera: camera, photo: photo, photoRead: photoRead)
        require(app.buttons[A11y.listAdd].firstMatch, timeout: 15)
        return app
    }

    func require(_ element: XCUIElement, timeout: TimeInterval = 6,
                 file: StaticString = #filePath, line: UInt = #line) {
        if !element.exists {
            XCTAssertTrue(element.waitForExistence(timeout: timeout), "Expected \(element)", file: file, line: line)
        }
    }

    /// Look up several controls in a single frame, even when the displayed state is short lived.
    func find(_ id: String, in node: any XCUIElementSnapshot) -> (any XCUIElementSnapshot)? {
        if node.identifier == id { return node }
        for child in node.children {
            if let match = find(id, in: child) { return match }
        }
        return nil
    }

    /// Poll the rendered UI when an accessibility predicate cannot express readiness.
    func waitUntil(timeout: Duration, _ ready: () throws -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now + timeout
        repeat {
            if try ready() { return true }
            try await Task.sleep(for: .milliseconds(200))
        } while ContinuousClock.now < deadline
        return false
    }

    /// XCTest can publish the new orientation before the sheet and keyboard
    /// finish moving. Check both edges of the active field on two observations.
    func checkFieldAfterRotation(_ field: XCUIElement, in app: XCUIApplication, portrait: Bool = false,
                                 file: StaticString = #filePath, line: UInt = #line) async throws {
        let keyboard = app.keyboards.firstMatch
        let bar = app.navigationBars.firstMatch
        var previous: [CGRect] = []
        let settled = try await waitUntil(timeout: .seconds(4)) {
            guard keyboard.exists, field.exists, bar.exists else { return false }
            let window = app.frame
            let keys = keyboard.frame
            let title = bar.frame
            let input = field.frame
            let frames = [window, keys, title, input]
            defer { previous = frames }
            return frames == previous && (window.height > window.width) == portrait
                && keys.intersects(window) && keys.width <= window.width + 1
                && !input.isEmpty && window.contains(input) && field.isHittable
                && input.minY >= title.maxY - 1 && input.maxY <= keys.minY + 1
        }
        XCTAssertTrue(settled, "Expected \(field.identifier) between toolbar and keyboard. Frames \(previous)",
                      file: file, line: line)
    }

    func qrPayloads(in element: XCUIElement) throws -> [String] {
        let image = try XCTUnwrap(element.screenshot().image.cgImage)
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                                 options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        return detector.features(in: CIImage(cgImage: image)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }

    func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        require(element, file: file, line: line)
        if !element.isHittable {
            XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 4),
                          "Unreachable control \(element)", file: file, line: line)
        }
        element.tap()
    }

    func scrollAndTap(_ element: XCUIElement, in app: XCUIApplication,
                      file: StaticString = #filePath, line: UInt = #line) {
        scrollTo(element, in: app)
        tap(element, file: file, line: line)
    }

    /// Sample well inside each phase of a ten-second account. This avoids
    /// observations exactly at the instant a preview appears or rolls over.
    func waitForPreview(_ visible: Bool, timer: XCUIElement,
                        file: StaticString = #filePath, line: UInt = #line) {
        let pattern = visible ? "^[2-4] s$" : "^[7-9] s$"
        let phase = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value MATCHES %@", pattern), object: timer)
        XCTAssertEqual(XCTWaiter.wait(for: [phase], timeout: 14), .completed, file: file, line: line)
    }

    func focusForShortcuts(_ field: XCUIElement, typing query: String = "",
                           file: StaticString = #filePath, line: UInt = #line) {
        tap(field)
        if let first = query.first {
            // typeText alone doesn't establish a hardware keyboard session on iPadOS 27.
            field.typeKey(XCUIKeyboardKey(rawValue: String(first)), modifierFlags: [])
            if query.count > 1 { field.typeText(String(query.dropFirst())) }
            XCTAssertEqual(field.value as? String, query, file: file, line: line)
            return
        }
        // Moving the caret in an empty iPadOS 27 search field can leave XCTest
        // waiting for an animation after the field is already focused.
        if #available(iOS 27, *), UIDevice.current.userInterfaceIdiom == .pad { return }
        // On earlier runtimes the first modified HID event can become a literal
        // character. Send each shortcut once and check its observable effect.
        let value = field.value as? String
        field.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertEqual(field.value as? String, value, file: file, line: line)
    }

    func assertSearchPaste(_ text: String, in app: XCUIApplication,
                           file: StaticString = #filePath, line: UInt = #line) {
        let search = id(A11y.dockSearch, in: app)
        tap(search, file: file, line: line)
        search.press(forDuration: 0.8)
        tap(pasteItem(in: app), file: file, line: line)
        let pasted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text), object: search)
        XCTAssertEqual(XCTWaiter.wait(for: [pasted], timeout: 4), .completed, file: file, line: line)
    }

    func settings(_ app: XCUIApplication) {
        tap(app.buttons[A11y.listPreferences].firstMatch)
        require(app.buttons[A11y.prefsTimeout])
    }

    func goBack(_ app: XCUIApplication) {
        // A compact display with a system side strip puts Back outside the navigation bar.
        let sideButton = app.buttons["BackButton"].firstMatch
        if XCUIScreen.screens.count > 1, sideButton.waitForExistence(timeout: 2) {
            tap(sideButton)
        } else {
            tap(app.navigationBars.buttons.firstMatch)
        }
    }

    func cancelSystemPhotoPicker(in app: XCUIApplication,
                                 file: StaticString = #filePath, line: UInt = #line) {
        // iOS briefly exposes a Cancel button on the loading screen. A tap
        // during the handoff to the Photos process can leave the picker open.
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.images.matching(identifier: "PXGGridLayout-Info").firstMatch.exists
                || app.segmentedControls.firstMatch.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 15), .completed, file: file, line: line)
        let labels = ["Отмена", "Отменить", "Cancel"]
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
        tap(cancel, file: file, line: line)
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 6), file: file, line: line)
    }

    func selectAddMethod(_ method: String, in app: XCUIApplication) {
        tap(app.buttons[A11y.listAdd].firstMatch)
        let button = app.buttons[method]
        require(button)
        // The medium sheet scrolls independently of the list behind it.
        if !button.isHittable { app.buttons[A11y.addSheetScanQR].swipeUp() }
        tap(button)
    }

    func requireExpandedForm(_ title: String, in app: XCUIApplication,
                             file: StaticString = #filePath, line: UInt = #line) {
        let bar = app.navigationBars[title]
        require(bar, file: file, line: line)
        let limit = app.frame.height / 4
        if bar.frame.minY >= limit {
            let expanded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                bar.frame.minY < limit
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [expanded], timeout: 4), .completed,
                           "The \(title) sheet did not expand", file: file, line: line)
        }
        XCTAssertTrue(bar.exists, file: file, line: line)
    }

    /// The empty card exists behind the detail before the navigation transition ends.
    /// Wait for the whole button to be in place, then use it before relaunching.
    func checkReturnAfterDeletion(_ app: XCUIApplication, file: StaticString = #filePath,
                                  line: UInt = #line) async throws {
        let add = app.buttons[A11y.listEmptyAdd]
        let window = app.frame
        var previous = CGRect.null
        let settled = try await waitUntil(timeout: .seconds(5)) {
            guard add.exists && add.isHittable else { return false }
            let frame = add.frame
            defer { previous = frame }
            return window.contains(frame) && abs(frame.midX - window.midX) < 1 && frame == previous
        }
        XCTAssertTrue(settled, "Add did not settle after deletion", file: file, line: line)
        XCTAssertFalse(app.staticTexts["Account not found"].exists, file: file, line: line)
        XCTAssertFalse(app.buttons[A11y.detailCopy].exists, file: file, line: line)
        tap(add, file: file, line: line)
        require(app.buttons[A11y.addSheetManual], file: file, line: line)
        tap(app.buttons["Close"], file: file, line: line)
        require(id(A11y.listEmpty, in: app), file: file, line: line)
    }

    func details(_ account: SeedAccount, in app: XCUIApplication) {
        let row = app.otherElements[A11y.row(account.issuer, account.name)]
        require(row)
        // Keep the entire swipe inside the cell. The standard high-velocity
        // gesture can leave the compact screen before the list starts tracking it.
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5))
        let end = row.coordinate(withNormalizedOffset: CGVector(dx: 0.13, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
        tap(app.buttons["Details"])
        require(app.buttons[A11y.detailCopy])
    }

    func enterPassword(_ value: String, in app: XCUIApplication) {
        typeSecure(value, into: app.secureTextFields[A11y.loginPassword])
        scrollAndTap(app.buttons[A11y.loginSubmit], in: app)
    }

    func checkSwitch(_ identifier: String, _ expected: Bool, in app: XCUIApplication,
                     file: StaticString = #filePath, line: UInt = #line) {
        let control = app.switches[identifier].firstMatch
        require(control, file: file, line: line)
        if (control.value as? String) == (expected ? "1" : "0") { return }
        let matches = NSPredicate(format: "value == %@", expected ? "1" : "0")
        let updated = XCTNSPredicateExpectation(predicate: matches, object: control)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 6), .completed, identifier, file: file, line: line)
    }
}

@MainActor
extension XCTestCase {
    func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        // The offline report exports only these named simulator screenshots.
        shot.name = "Review-" + name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func leaveAndReturn(_ app: XCUIApplication) {
        if XCUIScreen.screens.count > 1 {
            // Home can target the inactive display on a dual-screen simulator.
            // Switching apps exercises the same background lifecycle.
            XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        } else {
            XCUIDevice.shared.press(.home)
        }
        let background = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.state == .runningBackground || app.state == .runningBackgroundSuspended
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [background], timeout: 10), .completed)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
    }
}
#endif
