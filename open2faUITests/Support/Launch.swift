import XCTest

struct SeedAccount: Encodable {
    var name: String
    var issuer: String
    var secret: String
    var type: String = "totp"
    var counter: UInt = 0
    var favorite: Bool = false
    var tags: [String] = []
    var period: Int = 30
}

enum CloudMode: String { case off, empty, sameVault, foreignVault, offline, conflict, unverified }
enum BiometricsMode: String { case none, success, failure }

@MainActor
func launchApp(seedPassword: String? = nil, accounts: [SeedAccount] = [], biometrics: BiometricsMode = .none,
               cloud: CloudMode = .off, lockTimeout: Double? = nil, broken: Int? = nil,
               defaults: [String: Bool] = [:], twoFASFixture: UUID? = nil,
               language: String = "en", accessibilitySize: Bool = false, legacyVault: Bool = false,
               simulateInteractions: Bool = false) -> XCUIApplication {
    let app = XCUIApplication()
    var arguments = ["-uiTesting", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ru" ? "ru_RU" : "en_US"]
    if accessibilitySize {
        arguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    }
    if let twoFASFixture { arguments += ["-uiTwoFASFixture", twoFASFixture.uuidString] }
    if let seedPassword { arguments += ["-uiSeedPassword", seedPassword] }
    if legacyVault { arguments.append("-uiLegacyVault") }
    if simulateInteractions { arguments.append("-uiSimulateInteractions") }
    if biometrics != .none { arguments += ["-uiBiometrics", biometrics.rawValue] }
    if cloud != .off { arguments += ["-uiCloud", cloud.rawValue] }
    if let lockTimeout { arguments += ["-uiLockTimeout", String(lockTimeout)] }
    if let broken { arguments += ["-uiBroken", String(broken)] }
    if !defaults.isEmpty {
        let encoded = defaults.map { "\($0.key)=\($0.value ? "true" : "false")" }.joined(separator: ",")
        arguments += ["-uiDefaults", encoded]
    }
    app.launchArguments = arguments
    if !accounts.isEmpty, let data = try? JSONEncoder().encode(accounts), let json = String(data: data, encoding: .utf8) {
        app.launchEnvironment["UITEST_ACCOUNTS"] = json
    }
    app.launch()
    return app
}

extension XCTestCase {
    /// Toolbar items expose the same identifier on the container and the button. The button is the control.
    @MainActor
    func id(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let buttons = app.buttons.matching(identifier: identifier)
        if buttons.count > 0 { return buttons.firstMatch }
        let switches = app.switches.matching(identifier: identifier)
        if switches.count > 0 { return switches.firstMatch }
        return app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The row and the knob are both switches. The knob is the narrow control on the right.
    @MainActor
    func tapSwitch(_ identifier: String, in app: XCUIApplication) {
        let row = app.switches[identifier].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    }

    /// A field under the keyboard reports itself as hittable, but the tap never moves focus.
    @MainActor
    func typeSecure(_ text: String, into element: XCUIElement) {
        let app = XCUIApplication()
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        bringAboveKeyboard(element, in: app)
        let point = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for _ in 0..<3 {
            point.tap()
            if hasKeyboardFocus(element) { break }
        }
        XCTAssertTrue(hasKeyboardFocus(element), "\(element.identifier) did not take keyboard focus")
        element.typeText(text)
        if element.elementType == .secureTextField {
            XCTAssertEqual((element.value as? String)?.count, text.count, "Unexpected password length in \(element.identifier)")
        }
    }

    @MainActor
    func deleteText(in element: XCUIElement, count: Int) {
        bringAboveKeyboard(element, in: XCUIApplication())
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let deletes = String(repeating: XCUIKeyboardKey.delete.rawValue, count: count)
        element.typeText(deletes)
    }

    /// Form controls below the keyboard are absent from the tree until scrolled into view.
    @MainActor
    func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        bringAboveKeyboard(element, in: app)
    }

    @MainActor
    private func bringAboveKeyboard(_ element: XCUIElement, in app: XCUIApplication) {
        let keyboard = app.keyboards.firstMatch
        for _ in 0..<8 {
            guard element.exists else { swipeForm(in: app, up: true); continue }
            // XCTest reports the keyboard without its password / QuickType accessory.
            let bottom = keyboard.exists ? keyboard.frame.minY - 52 : app.frame.maxY
            let center = element.frame.midY
            if center > 80, center < bottom - 8, element.isHittable { return }
            swipeForm(in: app, up: center >= bottom - 8)
        }
    }

    @MainActor
    private func swipeForm(in app: XCUIApplication, up: Bool) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.4 : 0.25))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.2 : 0.45))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    @MainActor
    private func hasKeyboardFocus(_ element: XCUIElement) -> Bool {
        // The full debug tree can mention a *different* focused field.
        element.debugDescription.split(separator: "\n").first { $0.contains("Attributes:") }?
            .contains("Keyboard Focused") == true
    }

    @MainActor
    func dismissAlert(button: String, in app: XCUIApplication) {
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        alert.buttons[button].tap()
    }
}
