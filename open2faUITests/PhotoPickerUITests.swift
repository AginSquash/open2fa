#if targetEnvironment(simulator)
import XCTest

/// Check the rendered thumbnail before selecting it, even on a manually chosen simulator.
@MainActor
final class PhotoPickerUITests: VaultUITestCase {
    private func matchesStripes(_ thumbnail: XCUIElement) throws -> Bool {
        let image = try XCTUnwrap(thumbnail.screenshot().image.cgImage)
        for (index, location) in [0.16, 0.5, 0.84].enumerated() {
            let rgb = try sampledRGB(image, at: location)
            for channel in rgb.indices {
                if channel == index ? rgb[channel] < 210 : rgb[channel] > 45 { return false }
            }
        }
        return true
    }

    private func selectSample(in app: XCUIApplication, stripes: Bool = false) async throws {
        let photos = app.images.matching(identifier: "PXGGridLayout-Info")
        // The system's private access notice can fill the whole viewport
        // at the largest text size. Scroll the picker, not the sheet below it.
        let grid = app.scrollViews["photosView_content_scroll_view"].firstMatch
        let notice = app.otherElements["PXGSingleViewContainerView_AX"].firstMatch
        var scrolled = false
        let visible = try await waitUntil(timeout: .seconds(15)) {
            if !scrolled, notice.exists, grid.exists, notice.frame.maxY >= grid.frame.maxY {
                grid.swipeUp()
                scrolled = true
            }
            return photos.firstMatch.exists
        }
        guard visible else {
            XCTFail("The system photo picker has no visible thumbnails")
            return
        }
        let payload = "otpauth://hotp/Album:alice?issuer=Album&secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&counter=1"
        var selected: XCUIElement?
        var previousFrame: CGRect?
        let available = try await waitUntil(timeout: .seconds(7)) {
            selected = try photos.allElementsBoundByIndex.prefix(2).first { candidate in
                if stripes { return try matchesStripes(candidate) }
                return try qrPayloads(in: candidate) == [payload]
            }
            // A tap while the Photos grid is decelerating can stop scrolling
            // instead of selecting the photo. Recheck both the payload and frame.
            let frame = selected?.frame
            defer { previousFrame = frame }
            return frame != nil && previousFrame == frame
        }
        guard available, let photo = selected else {
            XCTFail("No matching test thumbnail. Run ./scripts/test-ui.py on a fresh simulator.")
            return
        }
        // iOS 26 exposes grid thumbnails as non-hittable images in a remote view.
        // Tap the verified thumbnail's center without relying on fixed screen coordinates.
        let frame = photo.frame
        let window = app.frame
        guard window.contains(CGPoint(x: frame.midX, y: frame.midY)) else {
            XCTFail("The verified thumbnail is outside the visible photo picker")
            return
        }
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX - window.minX, dy: frame.midY - window.minY)).tap()
    }

    private func confirm(_ app: XCUIApplication) {
        let name = app.textFields[A11y.addName]
        require(name, timeout: 15)
        XCTAssertEqual(name.value as? String, "alice")
        XCTAssertEqual(app.textFields[A11y.addIssuer].value as? String, "Album")
        let code = app.buttons[A11y.code("Album", "alice")]
        XCTAssertFalse(code.exists)
        requireExpandedForm("Confirm Account", in: app)
        capture("Photos-Confirm")
        scrollAndTap(app.buttons[A11y.addSave], in: app)
        require(code)
        XCTAssertEqual(code.value as? String, "2 8 7 0 8 2")
    }

    func testUnavailablePhotoIsDistinguishedFromMissingQRAndAllowsManualEntry() async throws {
        let app = openVault(photoRead: .unavailable)
        selectAddMethod(A11y.addSheetImageQR, in: app)
        try await selectSample(in: app)
        require(app.alerts.firstMatch, timeout: 12)
        capture("Photo-Read-Failure")
        require(app.alerts.staticTexts["Could not open this photo. Try another image or enter the key manually."])
        XCTAssertFalse(app.staticTexts["No QR code found in the image"].exists)
        dismissAlert(button: "OK", in: app)
        tap(app.buttons[A11y.addSheetManual])
        require(app.textFields[A11y.addName])
        XCTAssertFalse(app.buttons[A11y.addSubmit].isEnabled)
    }

    func testScannerResumesAfterUnavailablePhoto() async throws {
        let app = openVault(camera: "readyWithTorch", photoRead: .unavailable)
        selectAddMethod(A11y.addSheetScanQR, in: app)
        let torch = app.buttons[A11y.scannerTorch]
        tap(torch)
        XCTAssertTrue(torch.isSelected)
        tap(app.buttons["From Photos"])
        try await selectSample(in: app)
        require(app.alerts.staticTexts["Could not open this photo. Try another image or enter the key manually."], timeout: 12)
        dismissAlert(button: "OK", in: app)
        require(torch)
        XCTAssertFalse(torch.isSelected)
        // The rejected album image must not be used by the next camera scan.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.36)).tap()
        require(app.textFields[A11y.addIssuer])
        XCTAssertEqual(app.textFields[A11y.addIssuer].value as? String, "GitHub")
        requireExpandedForm("Confirm Account", in: app)
    }

    func testCancellingSlowPhotoReadAllowsImmediateRetryWithDifferentImage() async throws {
        let app = openVault(photoRead: .delayed)
        selectAddMethod(A11y.addSheetImageQR, in: app)
        try await selectSample(in: app, stripes: true)
        let cancel = app.buttons[A11y.photoReadCancel]
        require(cancel)
        // The system Photos sheet can still intercept touches after our
        // controls appear in the accessibility tree.
        require(app.staticTexts["Opening photo…"])
        XCTAssertTrue(cancel.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(cancel.label, "Cancel")
        capture("Photo-Opening")
        XCTAssertGreaterThanOrEqual(cancel.frame.height, 44)
        try assertRenderedContrast(cancel, minimum: 4.5)
        tap(cancel)
        tap(app.buttons[A11y.addSheetImageQR])
        try await selectSample(in: app)
        confirm(app)
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testCancellingPhotoTransferRestoresTheScannerWithLargeRussianText() async throws {
        let app = launchApp(seedPassword: password, biometrics: .success, language: "ru",
                            textSize: .accessibilityExtraExtraExtraLarge, dark: true,
                            camera: "readyWithTorch", photoRead: .delayed)
        require(app.buttons[A11y.listAdd], timeout: 15)
        selectAddMethod(A11y.addSheetScanQR, in: app)
        let light = app.buttons[A11y.scannerTorch]
        tap(light)
        XCTAssertTrue(light.isSelected)
        tap(app.buttons["Из фото"])
        try await selectSample(in: app)
        let cancel = app.buttons[A11y.photoReadCancel]
        let loading = app.staticTexts["Открываем фото…"]
        require(loading)
        require(cancel)
        XCTAssertEqual(cancel.label, "Отмена")
        capture("Scanner-Photo-Opening-AX")
        XCTAssertTrue(cancel.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(app.frame.contains(cancel.frame))
        XCTAssertLessThan(loading.frame.maxY, cancel.frame.minY)
        try assertRenderedContrast(cancel, minimum: 4.5)
        tap(cancel)
        require(light)
        XCTAssertFalse(light.isSelected)
        tap(app.buttons["Вручную"])
        require(app.textFields[A11y.addName])
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testChooseQRFromPhotoLibrary() async throws {
        let app = openVault()
        selectAddMethod(A11y.addSheetImageQR, in: app)
        try await selectSample(in: app)
        confirm(app)
    }

    func testChoosePhotoWhileCameraIsUnavailable() async throws {
        let app = openVault(camera: "denied")
        selectAddMethod(A11y.addSheetScanQR, in: app)
        tap(app.buttons["From Photos"])
        try await selectSample(in: app)
        confirm(app)
    }

    func testScannerPhotoWithoutACodeShowsTheErrorAfterDismissal() async throws {
        let app = openVault(camera: "denied")
        selectAddMethod(A11y.addSheetScanQR, in: app)
        tap(app.buttons["From Photos"])
        try await selectSample(in: app, stripes: true)
        require(app.alerts["Error"].staticTexts["No QR code found in the image"])
        dismissAlert(button: "OK", in: app)
        XCTAssertFalse(app.buttons[A11y.addSave].exists)
        tap(app.buttons[A11y.addSheetScanQR])
        tap(app.buttons["Enter key manually"])
        require(app.textFields[A11y.addName])
        XCTAssertFalse(app.buttons[A11y.addSubmit].isEnabled)
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testImageWithoutACodeExplainsTheErrorAndAllowsAnotherChoice() async throws {
        let app = openVault()
        selectAddMethod(A11y.addSheetImageQR, in: app)
        try await selectSample(in: app, stripes: true)
        require(app.alerts["Error"].staticTexts["No QR code found in the image"])
        dismissAlert(button: "OK", in: app)
        XCTAssertFalse(app.buttons[A11y.addSave].exists)
        tap(app.buttons[A11y.addSheetImageQR])
        try await selectSample(in: app)
        confirm(app)
    }
}
#endif
