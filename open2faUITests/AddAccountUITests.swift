#if !targetEnvironment(macCatalyst)
import XCTest

@MainActor
final class AddAccountUITests: VaultUITestCase {
    // RFC 4226 key. The first two HOTP values are stable across time zones and devices.
    private let hotp = "otpauth://hotp/Acme:anna?issuer=Acme&secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&counter=0"

    func testInvalidSecretAndOverflowCounterStayInEditor() {
        let app = openVault()
        selectAddMethod(A11y.addSheetManual, in: app)
        let submit = app.buttons[A11y.addSubmit]
        let save = app.buttons[A11y.addSave]
        require(submit)
        XCTAssertFalse(submit.isEnabled)
        XCTAssertFalse(save.isEnabled)
        tap(app.buttons["HOTP"])
        typeSecure("bank", into: app.textFields[A11y.addName])
        let secret = app.textFields[A11y.addSecret]
        typeSecure("0000", into: secret)
        XCTAssertFalse(id(A11y.addLivePreview, in: app).exists)
        tap(submit)
        dismissAlert(button: "OK", in: app)
        deleteText(in: secret, count: 4)
        typeSecure(sample.secret, into: secret)
        let counter = app.textFields[A11y.addCounter]
        typeSecure("18446744073709551616", into: counter)
        XCTAssertFalse(id(A11y.addLivePreview, in: app).exists)
        tap(submit)
        dismissAlert(button: "OK", in: app)
        XCTAssertEqual(app.textFields[A11y.addName].value as? String, "bank")
        XCTAssertFalse(app.otherElements[A11y.row("", "bank")].exists)
    }

    func testPasteHOTPInManualEntryAndAdvanceFromRowAndDetail() {
        let app = openVault(clipboard: hotp)
        selectAddMethod(A11y.addSheetManual, in: app)
        tap(app.buttons[A11y.addPaste])
        let kinds = id(A11y.addType, in: app)
        require(kinds)
        XCTAssertGreaterThanOrEqual(kinds.frame.height, 44)
        XCTAssertTrue(kinds.buttons["HOTP"].isSelected)
        XCTAssertEqual(app.textFields[A11y.addName].value as? String, "anna")
        XCTAssertEqual(app.textFields[A11y.addIssuer].value as? String, "Acme")
        XCTAssertEqual(app.textFields[A11y.addCounter].value as? String, "0")
        require(id(A11y.addLivePreview, in: app))
        tap(app.buttons[A11y.addSubmit])
        let code = app.buttons[A11y.code("Acme", "anna")]
        require(code)
        XCTAssertEqual(code.value as? String, "7 5 5 2 2 4")
        tap(app.buttons[A11y.advanceHOTP])
        XCTAssertEqual(code.value as? String, "2 8 7 0 8 2")
        XCTAssertFalse(id(A11y.copiedToast, in: app).exists)
        details(SeedAccount(name: "anna", issuer: "Acme", secret: ""), in: app)
        let detail = id(A11y.detailCode, in: app)
        XCTAssertEqual(detail.value as? String, "2 8 7 0 8 2")
        tap(app.buttons[A11y.detailNextHOTP])
        XCTAssertEqual(detail.value as? String, "3 5 9 1 5 2")
        goBack(app)
        require(code)
        XCTAssertEqual(code.value as? String, "3 5 9 1 5 2")
    }

    func testPastingTimeBasedLinkReplacesCounterAndKeepsItsParameters() {
        let link = "otpauth://totp/Acme:anna?secret=\(sample.secret)&issuer=Acme&digits=8&period=60&algorithm=SHA512"
        let app = openVault(clipboard: link)
        selectAddMethod(A11y.addSheetManual, in: app)
        tap(app.buttons["HOTP"])
        require(app.textFields[A11y.addCounter])
        tap(app.buttons[A11y.addPaste])
        XCTAssertTrue(app.buttons["TOTP"].isSelected)
        XCTAssertFalse(app.textFields[A11y.addCounter].exists)
        require(id(A11y.addLivePreview, in: app))
        tap(app.buttons[A11y.addSubmit])
        let code = app.buttons[A11y.code("Acme", "anna")]
        require(code)
        XCTAssertEqual((code.value as? String)?.filter(\.isNumber).count, 8)
        details(SeedAccount(name: "anna", issuer: "Acme", secret: sample.secret), in: app)
        require(app.staticTexts["TOTP · SHA512 · 8 digits · 60 s"])
    }

    func testSwitchingAPastedSteamKeyToNumericRestoresAValidDigitCount() {
        let link = "otpauth://totp/Steam:alice?secret=\(sample.secret)&issuer=Steam&digits=5"
        let app = openVault(clipboard: link)
        selectAddMethod(A11y.addSheetManual, in: app)
        tap(app.buttons[A11y.addPaste])
        XCTAssertTrue(app.buttons["Steam Guard"].isSelected)
        require(id(A11y.addLivePreview, in: app))
        XCTAssertFalse(app.buttons["Advanced"].exists)
        tap(app.buttons["TOTP"])
        scrollAndTap(app.buttons["Advanced"], in: app)
        let six = app.segmentedControls[A11y.addDigits].buttons["6"]
        require(six)
        XCTAssertTrue(six.isSelected)
        tap(app.buttons[A11y.addSubmit])
        let code = app.buttons[A11y.code("Steam", "alice")]
        require(code)
        XCTAssertEqual((code.value as? String)?.filter(\.isNumber).count, 6)
        details(SeedAccount(name: "alice", issuer: "Steam", secret: sample.secret), in: app)
        require(app.staticTexts["TOTP · SHA1 · 6 digits · 30 s"])
    }

    func testSubmitKeyWithNoNameKeepsTheSecretUntilTheNameIsEntered() {
        let app = openVault()
        selectAddMethod(A11y.addSheetManual, in: app)
        let secret = app.textFields[A11y.addSecret]
        typeSecure(sample.secret + "\n", into: secret)
        require(app.alerts.firstMatch.staticTexts["Name cannot be empty"])
        dismissAlert(button: "OK", in: app)
        XCTAssertEqual(secret.value as? String, sample.secret)
        XCTAssertFalse(app.buttons[A11y.addSubmit].isEnabled)
        typeSecure(sample.name, into: app.textFields[A11y.addName])
        tap(app.buttons[A11y.addSubmit])
        require(app.buttons[A11y.code("", sample.name)])
    }

    func testManualAdvancedParametersPersistAfterSaving() {
        let app = openVault(clipboard: sample.secret)
        selectAddMethod(A11y.addSheetManual, in: app)
        tap(app.buttons[A11y.addPaste])
        typeSecure("anna", into: app.textFields[A11y.addName])
        scrollAndTap(app.buttons["Advanced"], in: app)
        let digits = app.segmentedControls[A11y.addDigits]
        require(digits)
        let eight = digits.buttons["8"]
        scrollAndTap(eight, in: app)
        XCTAssertGreaterThanOrEqual(digits.frame.width, 3 * 44)
        XCTAssertTrue(eight.isSelected)
        scrollAndTap(app.buttons[A11y.addPeriod + "-Increment"], in: app)
        scrollAndTap(app.buttons[A11y.addAlgorithm], in: app)
        tap(app.buttons["SHA256"])
        scrollAndTap(app.buttons[A11y.addSave], in: app)
        let code = app.buttons[A11y.code("", "anna")]
        require(code)
        XCTAssertEqual((code.value as? String)?.filter(\.isNumber).count, 8)
        details(SeedAccount(name: "anna", issuer: "", secret: ""), in: app)
        require(app.staticTexts["TOTP · SHA256 · 8 digits · 31 s"])
    }

    func testEmptyClipboardDoesNotOfferImportOrDiscardManualEntry() {
        let app = openVault()
        tap(app.buttons[A11y.listAdd])
        require(app.buttons[A11y.addSheetManual])
        XCTAssertFalse(app.buttons[A11y.addSheetClipboard].exists)
        tap(app.buttons[A11y.addSheetManual])
        let name = app.textFields[A11y.addName]
        typeSecure("Draft", into: name)
        scrollAndTap(app.buttons[A11y.addPaste], in: app)
        require(app.alerts["Error"].staticTexts["Nothing to paste"])
        dismissAlert(button: "OK", in: app)
        XCTAssertEqual(name.value as? String, "Draft")
        XCTAssertFalse(app.buttons[A11y.addSubmit].isEnabled)
    }

    func testClipboardConfirmationCanBeCancelledAndReopened() {
        let app = openVault(clipboard: hotp)
        selectAddMethod(A11y.addSheetClipboard, in: app)
        require(app.textFields[A11y.addName])
        goBack(app)
        tap(app.buttons["Close"])
        require(id(A11y.listEmpty, in: app))
        selectAddMethod(A11y.addSheetClipboard, in: app)
        tap(app.buttons["Favorite"])
        require(app.buttons["Unfavorite"])
        typeSecure("Work, Work", into: app.textFields[A11y.addTags])
        scrollAndTap(app.buttons[A11y.addSave], in: app)
        require(app.buttons[A11y.filterPill("Work")])
        XCTAssertEqual(app.buttons.matching(identifier: A11y.filterPill("Work")).count, 1)
        let code = app.buttons[A11y.code("Acme", "anna")]
        require(code)
        XCTAssertEqual(code.value as? String, "7 5 5 2 2 4")
        details(SeedAccount(name: "anna", issuer: "Acme", secret: ""), in: app)
        XCTAssertEqual(app.buttons[A11y.detailPin].label, "Unfavorite")
    }

    func testClipboardImageUsesTheQRDecoderAndRequiresConfirmation() {
        let app = launchApp(seedPassword: password, biometrics: .success, clipboardQR: hotp)
        selectAddMethod(A11y.addSheetClipboard, in: app)
        let name = app.textFields[A11y.addName]
        require(name)
        XCTAssertEqual(name.value as? String, "anna")
        XCTAssertEqual(app.textFields[A11y.addIssuer].value as? String, "Acme")
        XCTAssertFalse(app.buttons[A11y.code("Acme", "anna")].exists)
        scrollAndTap(app.buttons[A11y.addSave], in: app)
        let code = app.buttons[A11y.code("Acme", "anna")]
        require(code)
        XCTAssertEqual(code.value as? String, "7 5 5 2 2 4")
    }

    func testQRImageDecodesIntoEditableConfirmation() {
        let uri = "otpauth://totp/Server:lee?secret=JBSWY3DPEHPK3PXP&issuer=Server&digits=8&period=60&algorithm=SHA512"
        let app = openVault(photo: uri)
        selectAddMethod(A11y.addSheetImageQR, in: app)
        require(app.staticTexts["TOTP · SHA512 · 8 digits · 60 s"])
        let name = app.textFields[A11y.addName]
        XCTAssertEqual(name.value as? String, "lee")
        deleteText(in: name, count: 3)
        XCTAssertFalse(app.buttons[A11y.addSave].isEnabled)
        typeSecure("bob", into: name)
        scrollAndTap(app.buttons[A11y.addSave], in: app)
        let code = app.buttons[A11y.code("Server", "bob")]
        require(code)
        XCTAssertEqual((code.value as? String)?.filter(\.isNumber).count, 8)
    }

    func testUnrelatedClipboardTextCannotCreateAnAccount() {
        let app = openVault(clipboard: "Ordinary text")
        selectAddMethod(A11y.addSheetClipboard, in: app)
        require(app.alerts["Error"].staticTexts["Nothing to paste"])
        dismissAlert(button: "OK", in: app)
        require(app.buttons[A11y.addSheetManual])
        XCTAssertFalse(app.buttons[A11y.addSave].exists)
        tap(app.buttons["Close"])
        require(id(A11y.listEmpty, in: app))
    }

    func testMalformedClipboardAndNonAccountQRKeepAddMethodsAvailable() {
        let app = openVault(clipboard: "otpauth-migration://offline?data=AA==", photo: "not an account")
        selectAddMethod(A11y.addSheetClipboard, in: app)
        require(app.alerts["Error"])
        XCTAssertFalse(app.buttons[A11y.importConfirm].exists)
        dismissAlert(button: "OK", in: app)
        tap(app.buttons[A11y.addSheetImageQR])
        dismissAlert(button: "OK", in: app)
        tap(app.buttons["Close"])
        require(id(A11y.listEmpty, in: app))
    }

    func testCameraDeniedOffersSettingsAndManualEntry() {
        let app = openVault(camera: "denied")
        selectAddMethod(A11y.addSheetScanQR, in: app)
        require(app.staticTexts["Camera access is turned off"])
        require(app.descendants(matching: .any)["Open Settings"].firstMatch)
        require(app.buttons["From Photos"])
        tap(app.buttons["Enter key manually"])
        require(app.textFields[A11y.addName])
        requireExpandedForm("Manual entry", in: app)
        goBack(app)
        tap(app.buttons["Close"])
        require(id(A11y.listEmpty, in: app))
    }

    func testCameraRestrictionDoesNotOfferSettings() {
        let app = openVault(camera: "restricted")
        selectAddMethod(A11y.addSheetScanQR, in: app)
        require(app.staticTexts["Camera access is turned off"])
        XCTAssertFalse(app.descendants(matching: .any)["Open Settings"].firstMatch.exists)
        tap(app.buttons[A11y.scannerClose])
        require(app.buttons[A11y.addSheetManual])
    }

    func testCameraCanRetryAndThenSwitchToManualEntry() {
        let app = openVault(camera: "retry")
        selectAddMethod(A11y.addSheetScanQR, in: app)
        require(app.staticTexts["Camera unavailable"])
        XCTAssertFalse(app.descendants(matching: .any)["Open Settings"].firstMatch.exists)
        tap(app.buttons["Try again"])
        tap(app.buttons["Manual"])
        require(app.textFields[A11y.addName])
        XCTAssertFalse(app.buttons[A11y.addSubmit].isEnabled)
    }

    func testCancellingPhotoPickerReturnsToAddMethods() {
        let app = openVault()
        selectAddMethod(A11y.addSheetImageQR, in: app)
        cancelSystemPhotoPicker(in: app)
        require(app.buttons[A11y.addSheetManual])
        tap(app.buttons["Close"])
        require(id(A11y.listEmpty, in: app))
        XCTAssertEqual(id(A11y.listEmpty, in: app).label, "No accounts yet")
        require(app.staticTexts["Add your accounts using the button below"])
    }

    func testScannerRecoversAfterCancellingPhotosAndClosesOnBackground() {
        let app = openVault(camera: "ready")
        selectAddMethod(A11y.addSheetScanQR, in: app)
        let photos = app.buttons["From Photos"]
        tap(photos)
        cancelSystemPhotoPicker(in: app)
        require(app.staticTexts["Point the camera at a QR code"])
        tap(app.buttons[A11y.scannerClose])
        tap(app.buttons[A11y.addSheetScanQR])
        require(photos)
        leaveAndReturn(app)
        require(app.buttons[A11y.listAdd].firstMatch, timeout: 12)
        XCTAssertFalse(photos.exists)
        XCTAssertFalse(app.buttons[A11y.scannerClose].exists)
    }

    func testScannerFailureResetsTorchAndRetryAcceptsOnlyTheNextResult() {
        let app = openVault(camera: "failOnce")
        selectAddMethod(A11y.addSheetScanQR, in: app)
        let torch = app.buttons[A11y.scannerTorch]
        tap(torch)
        XCTAssertTrue(torch.isSelected)
        let viewfinder = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.36))
        viewfinder.tap()
        require(app.staticTexts["Camera unavailable"])
        XCTAssertFalse(app.textFields[A11y.addName].exists)
        XCTAssertFalse(app.descendants(matching: .any)["Open Settings"].firstMatch.exists)
        require(app.buttons["Enter key manually"])
        tap(app.buttons["Try again"])
        require(torch)
        XCTAssertFalse(torch.isSelected)
        viewfinder.tap()
        require(app.textFields[A11y.addName])
        XCTAssertEqual(app.textFields[A11y.addName].value as? String, "alice")
        requireExpandedForm("Confirm Account", in: app)
        scrollAndTap(app.buttons[A11y.addSave], in: app)
        let matchingRows = app.otherElements.matching(identifier: A11y.row("GitHub", "alice"))
        require(matchingRows.firstMatch)
        XCTAssertEqual(matchingRows.count, 1)
    }

    func testScannerResultOffersConfirmationBeforeAdding() {
        let app = openVault(camera: "ready")
        selectAddMethod(A11y.addSheetScanQR, in: app)
        require(app.buttons["Manual"])
        capture("Scanner")
        // CodeScanner's simulator sends its sample on a tap in the viewfinder.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.36)).tap()
        require(app.textFields[A11y.addName])
        XCTAssertEqual(app.textFields[A11y.addName].value as? String, "alice")
        XCTAssertEqual(app.textFields[A11y.addIssuer].value as? String, "GitHub")
        requireExpandedForm("Confirm Account", in: app)
        capture("Scanner-Confirm")
        scrollAndTap(app.buttons[A11y.addSave], in: app)
        require(app.otherElements[A11y.row("GitHub", "alice")])
    }
}
#endif
