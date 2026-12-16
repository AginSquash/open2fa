import XCTest

/// Public test vectors only. Each run exports a unique local document before
/// the user-facing import flow selects it using the system file picker.
struct PickerFixture {
    enum Format: String { case json, text = "txt", twoFAS = "2fas", qrImage = "png" }
    let id = UUID()
    let text: String
    let format: Format

    var name: String { "Open2FATest-" + id.uuidString }

    init(_ text: String, format: Format = .json) {
        self.text = text
        self.format = format
    }
}

#if !targetEnvironment(macCatalyst)
@MainActor
extension XCTestCase {
    func chooseLocalFile(name: String, in app: XCUIApplication) {
        let local = app.descendants(matching: .any)["On My iPhone"].firstMatch
        let file = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        if !file.waitForExistence(timeout: 3) {
            let browse = app.buttons["Browse"].firstMatch
            if browse.exists { browse.tap() }
            if local.waitForExistence(timeout: 3) { local.tap() }
        }
        XCTAssertTrue(file.waitForExistence(timeout: 10))
        file.tap()
    }

    func saveToLocalFiles(in app: XCUIApplication, name: String? = nil) {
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
            // Switch the system picker to hardware input before Select All.
            filename.typeKey(.leftArrow, modifierFlags: [])
            filename.typeKey(.rightArrow, modifierFlags: [])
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
}
#endif
