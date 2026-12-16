import UIKit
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
    var icon: String?
}

enum CloudMode: String {
    case off, empty, sameVault, unsignedHeader, foreignVault, offline, reconnectOnRetry
    case orphaned, changedAfterPreview, passwordConflict
    case conflict, counterConflict, remoteDeletion, damagedLocal, staleRepair, malformedAfterReview, unverified
}
enum BiometricsMode: String { case none, success, failure, missingKey, removalFailure, retryReveal, retryTouchID }
enum PhotoRead: String { case delayed, unavailable }
enum IncomingBackup: String { case sample, conflicting }

@MainActor
func launchApp(seedPassword: String? = nil, accounts: [SeedAccount] = [], biometrics: BiometricsMode = .none,
               cloud: CloudMode = .off, lockTimeout: Double? = nil, broken: Int? = nil,
               defaults: [String: Bool] = [:], document: PickerFixture? = nil,
               language: String = "en", textSize: UIContentSizeCategory? = nil, legacyVault: Bool = false,
               simulateInteractions: Bool = false, dark: Bool = false, reduceMotion: Bool = false,
               reduceTransparency: Bool = false,
               clipboard: String? = nil, clipboardQR: String? = nil, camera: String? = nil, photo: String? = nil,
               photoRead: PhotoRead? = nil,
               incomingBackup: IncomingBackup? = nil, desktopLayout: Bool = false, staticMenus: Bool = false,
               interruptCloudChange: Bool = false,
               captureOnReturn: Bool = false, diskVault: UUID? = nil,
               failFirstWrite: Bool = false, slowAccountReads: Bool = false) -> XCUIApplication {
    #if !targetEnvironment(macCatalyst)
    if UIDevice.current.userInterfaceIdiom == .phone && XCUIDevice.shared.orientation.isLandscape {
        XCUIDevice.shared.orientation = .portrait
    }
    #endif
    let app = XCUIApplication()
    var arguments = ["-uiTesting", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ru" ? "ru_RU" : "en_US"]
    if let textSize {
        arguments += ["-UIPreferredContentSizeCategoryName", textSize.rawValue]
    }
    if let document {
        arguments += ["-uiPickerFixture", document.id.uuidString]
        app.launchEnvironment["UITEST_DOCUMENT_TYPE"] = document.format.rawValue
        app.launchEnvironment["UITEST_DOCUMENT"] = document.text
    }
    if let seedPassword { arguments += ["-uiSeedPassword", seedPassword] }
    if let diskVault { arguments += ["-uiDiskVault", diskVault.uuidString] }
    if failFirstWrite { arguments.append("-uiFailFirstWrite") }
    if slowAccountReads { arguments.append("-uiSlowAccountReads") }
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
    if dark { arguments.append("-uiDark") }
    if reduceMotion { arguments.append("-uiReduceMotion") }
    if reduceTransparency { arguments.append("-uiReduceTransparency") }
    if staticMenus { arguments.append("-uiStaticMenus") }
    if desktopLayout { arguments.append("-uiDesktopLayout") }
    if let incomingBackup { arguments += ["-uiIncomingBackup", incomingBackup.rawValue] }
    if interruptCloudChange { arguments.append("-uiInterruptCloudChange") }
    if captureOnReturn { arguments.append("-uiCaptureOnReturn") }
    app.launchEnvironment["UITEST_CLIPBOARD"] = clipboard
    app.launchEnvironment["UITEST_CLIPBOARD_QR"] = clipboardQR
    app.launchEnvironment["UITEST_CAMERA"] = camera
    app.launchEnvironment["UITEST_PHOTO"] = photo
    app.launchEnvironment["UITEST_PHOTO_READ"] = photoRead?.rawValue
    app.launchArguments = arguments
    if !accounts.isEmpty, let data = try? JSONEncoder().encode(accounts), let json = String(data: data, encoding: .utf8) {
        app.launchEnvironment["UITEST_ACCOUNTS"] = json
    }
    app.launch()
    return app
}

#if !targetEnvironment(macCatalyst)
extension XCTestCase {
    /// continueAfterFailure can abort a method without running its Swift defer.
    @MainActor
    func rotateForTest(_ orientation: UIDeviceOrientation) {
        addTeardownBlock {
            await MainActor.run {
                if XCUIDevice.shared.orientation != .portrait { XCUIDevice.shared.orientation = .portrait }
            }
        }
        XCUIDevice.shared.orientation = orientation
    }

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
        if !row.exists { XCTAssertTrue(row.waitForExistence(timeout: 5)) }
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    }

    /// A field under the keyboard reports itself as hittable, but the tap never moves focus.
    @MainActor
    func typeSecure(_ text: String, into element: XCUIElement) {
        let app = XCUIApplication()
        if !element.exists { XCTAssertTrue(element.waitForExistence(timeout: 10)) }
        // A field can still be moving into view after the previous edit.
        // Re-tapping an active field in landscape can hit a letter on the keyboard.
        if !hasKeyboardFocus(element) {
            bringAboveKeyboard(element, in: app)
            let point = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            for _ in 0..<3 {
                point.tap()
                if hasKeyboardFocus(element) { break }
            }
        }
        XCTAssertTrue(hasKeyboardFocus(element), "\(element.identifier) did not take keyboard focus")
        element.typeText(text)
        if element.elementType == .secureTextField, (element.value as? String)?.count != text.count {
            // A busy simulator can deliver the final keyboard events after typeText returns.
            // Wait for the expected number of masked characters without typing again.
            let complete = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value MATCHES %@", ".{\(text.count)}"), object: element
            )
            XCTAssertEqual(XCTWaiter.wait(for: [complete], timeout: 5), .completed,
                           "Unexpected password length in \(element.identifier)")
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
        // In landscape the center of the phone can be a focused secure field.
        // Drag the margin above the keyboard instead of moving the insertion point.
        let short = UIDevice.current.userInterfaceIdiom == .phone && app.frame.width > app.frame.height
        let x: CGFloat = short ? 0.26 : 0.5
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: up && !short ? 0.4 : 0.25))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: up ? (short ? 0.04 : 0.2) : 0.45))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    @MainActor
    func hasKeyboardFocus(_ element: XCUIElement) -> Bool {
        // The full debug tree can mention a *different* focused field.
        element.debugDescription.split(separator: "\n").first { $0.contains("Attributes:") }?
            .contains("Keyboard Focused") == true
    }

    @MainActor
    func pasteItem(in app: XCUIApplication) -> XCUIElement {
        // The iPad keyboard also has a Paste button behind the open edit menu.
        // Only a menu item proves the action is offered in this field.
        app.menuItems["Paste"].firstMatch
    }

    @MainActor
    func dismissAlert(button: String, in app: XCUIApplication) {
        let alert = app.alerts.firstMatch
        if !alert.exists { XCTAssertTrue(alert.waitForExistence(timeout: 10)) }
        alert.buttons[button].tap()
    }
}
#endif
