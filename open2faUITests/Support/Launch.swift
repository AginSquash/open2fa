import XCTest

struct SeedAccount: Encodable {
    var name: String
    var issuer: String
    var secret: String
    var type: String = "totp"
    var counter: UInt = 0
    var favorite: Bool = false
    var tags: [String] = []
}

enum CloudMode: String { case off, empty, sameVault, foreignVault, offline }
enum BiometricsMode: String { case none, success, failure }

@MainActor
func launchApp(seedPassword: String? = nil, accounts: [SeedAccount] = [], biometrics: BiometricsMode = .none,
               cloud: CloudMode = .off, lockTimeout: Double? = nil, broken: Int? = nil,
               defaults: [String: Bool] = [:]) -> XCUIApplication {
    let app = XCUIApplication()
    var arguments = ["-uiTesting", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    if let seedPassword { arguments += ["-uiSeedPassword", seedPassword] }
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
    @MainActor
    func typeSecure(_ text: String, into element: XCUIElement) {
        element.tap()
        element.typeText(text)
    }

    @MainActor
    func dismissAlert(button: String, in app: XCUIApplication) {
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        alert.buttons[button].tap()
    }
}
