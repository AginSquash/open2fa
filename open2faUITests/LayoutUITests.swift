#if !targetEnvironment(macCatalyst)
import UIKit
import XCTest

@MainActor
final class LayoutUITests: VaultUITestCase {
    func testSwitchThumbContrastWhenOnInBothAppearances() throws {
        for dark in [false, true] {
            let app = launchApp(seedPassword: password, biometrics: .success, cloud: .empty,
                                language: "ru", dark: dark)
            require(app.buttons[A11y.listPreferences].firstMatch, timeout: 15)
            settings(app)
            checkSwitch(A11y.prefsBiometric, true, in: app)
            checkSwitch(A11y.prefsHide, false, in: app)
            capture(dark ? "Switches-Dark" : "Switches-Light")
            try assertSwitchThumbContrast(in: app.switches[A11y.prefsBiometric].firstMatch)
            app.terminate()
        }
    }

    func testServiceBadgesRemainVisibleWithUnknownAndCustomSymbols() throws {
        let accounts = [
            SeedAccount(name: "work", issuer: "Orbit", secret: sample.secret, icon: "unavailable.symbol.open2fa"),
            SeedAccount(name: "personal", issuer: "GitHub", secret: sample.secret, icon: "star.fill"),
            SeedAccount(name: "test", issuer: "@", secret: sample.secret)
        ]
        for dark in [false, true] {
            let app = launchApp(seedPassword: password, accounts: accounts, biometrics: .success, dark: dark)
            require(app.buttons[A11y.listAdd], timeout: 15)
            capture(dark ? "Service-Badges-Dark" : "Service-Badges-Light")
            for account in accounts {
                let row = app.buttons[A11y.code(account.issuer, account.name)]
                require(row)
                try assertVisibleServiceBadge(in: row)
            }
            app.terminate()
        }
    }

    private func typeFromCaption(_ identifier: String, in app: XCUIApplication,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let input = app.textFields[identifier]
        require(input, file: file, line: line)
        scrollTo(input, in: app)
        // Touch the row at caption height, above the single-line input.
        let point = input.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
        point.withOffset(CGVector(dx: 0, dy: -10)).tap()
        require(app.keyboards.firstMatch, file: file, line: line)
        app.typeText("xyz")
        XCTAssertTrue((input.value as? String)?.lowercased().contains("xyz") == true,
                      "Tapping the caption must focus \(identifier)", file: file, line: line)
    }

    func testManualEntryAcceptsTapsAboveTheAccountField() {
        let app = openVault()
        selectAddMethod(A11y.addSheetManual, in: app)
        requireExpandedForm("Manual entry", in: app)
        typeFromCaption(A11y.addName, in: app)
    }

    func testQRConfirmationAcceptsTapsAboveTheServiceField() {
        let app = openVault(clipboard: "otpauth://totp/Acme:alice?secret=JBSWY3DPEHPK3PXP&issuer=Acme")
        selectAddMethod(A11y.addSheetClipboard, in: app)
        requireExpandedForm("Confirm Account", in: app)
        typeFromCaption(A11y.addIssuer, in: app)
        XCTAssertEqual(app.textFields[A11y.addName].value as? String, "alice")
    }

    func testEditorAcceptsTapsAboveTheAccountField() {
        let app = openVault([sample])
        details(sample, in: app)
        tap(app.buttons[A11y.detailEdit])
        typeFromCaption(A11y.editName, in: app)
    }

    func testRotationPreservesEditSheetAndUnsavedName() async throws {
        let app = openVault([sample])
        details(sample, in: app)
        tap(app.buttons[A11y.detailEdit])
        let field = app.textFields[A11y.editName]
        require(field)
        deleteText(in: field, count: sample.name.count)
        typeSecure("Draft", into: field)
        rotateForTest(.landscapeLeft)
        let save = app.buttons[A11y.editSave]
        require(save)
        guard save.exists else { return }
        XCTAssertEqual(field.value as? String, "Draft")
        XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 4))
        try await checkFieldAfterRotation(field, in: app)
        capture("Editor-Landscape")
        XCUIDevice.shared.orientation = .portrait
        try await checkFieldAfterRotation(field, in: app, portrait: true)
        XCTAssertEqual(field.value as? String, "Draft")
        tap(save)
        require(app.staticTexts["Draft"].firstMatch)
        goBack(app)
        require(app.buttons[A11y.code(sample.issuer, "Draft")])
        XCTAssertFalse(app.buttons[A11y.code(sample.issuer, sample.name)].exists)
    }

    func testRotationPreservesSettingsNavigationAndPasswordFields() async throws {
        let app = openVault([sample])
        settings(app)
        tap(app.buttons[A11y.prefsChange])
        let current = app.secureTextFields[A11y.changeCurrent]
        let replacement = app.secureTextFields[A11y.changeNew]
        typeSecure(password, into: current)
        typeSecure("new master key 29", into: replacement)
        rotateForTest(.landscapeRight)
        require(replacement)
        guard replacement.exists else { return }
        XCTAssertEqual((replacement.value as? String)?.count, "new master key 29".count)
        XCTAssertEqual((current.value as? String)?.count, password.count)
        try await checkFieldAfterRotation(replacement, in: app)
        XCUIDevice.shared.orientation = .portrait
        try await checkFieldAfterRotation(replacement, in: app, portrait: true)
        typeSecure("new master key 29", into: app.secureTextFields[A11y.changeConfirm])
        XCTAssertTrue(app.buttons[A11y.changeSubmit].isEnabled)
        goBack(app)
        require(app.buttons[A11y.prefsChange])
        goBack(app)
        require(app.buttons[A11y.code(sample.issuer, sample.name)])
    }

    func testRotationPreservesManualKeyAndAllowsSavingInLandscape() async throws {
        let app = openVault(clipboard: sample.secret)
        selectAddMethod(A11y.addSheetManual, in: app)
        tap(app.buttons[A11y.addPaste])
        typeSecure("alice", into: app.textFields[A11y.addName])
        rotateForTest(.landscapeLeft)
        let save = app.buttons[A11y.addSubmit]
        require(save)
        guard save.exists else { return }
        XCTAssertEqual(app.textFields[A11y.addSecret].value as? String, sample.secret)
        XCTAssertTrue(save.isEnabled)
        try await checkFieldAfterRotation(app.textFields[A11y.addName], in: app)
        tap(save)
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        XCUIDevice.shared.orientation = .portrait
        let code = app.buttons[A11y.code("", "alice")]
        require(code)
        XCTAssertEqual((code.value as? String)?.filter(\.isNumber).count, 6)
    }

    func testRussianPasswordGuidanceWrapsAtLargestTextSize() {
        let app = launchApp(language: "ru", textSize: .accessibilityExtraExtraExtraLarge, reduceMotion: true)
        let create = app.buttons[A11y.onboardingCreate]
        require(create, timeout: 12)
        scrollAndTap(create, in: app)
        let password = app.secureTextFields[A11y.loginPassword]
        typeSecure("1234", into: password)
        let hint = app.staticTexts[A11y.loginPolicy]
        require(hint)
        scrollTo(hint, in: app)
        capture("Password-Checklist-Russian-AX")
        XCTAssertEqual(hint.label, "Пароль должен быть не короче 12 символов")
        XCTAssertGreaterThan(hint.frame.height, 55)
        XCTAssertTrue(app.frame.contains(hint.frame))
        let length = app.descendants(matching: .any)["Не короче 12 символов"].firstMatch
        let distinct = app.descendants(matching: .any)["Минимум 4 разных символа"].firstMatch
        require(length)
        require(distinct)
        XCTAssertEqual(length.value as? String, "Не выполнено")
        XCTAssertEqual(distinct.value as? String, "Выполнено")
        XCTAssertLessThanOrEqual(hint.frame.maxY, length.frame.minY)
        XCTAssertFalse(app.buttons[A11y.onboardingContinue].isEnabled)
    }

    func testWelcomeAndRestoreWithLargestRussianText() throws {
        let app = launchApp(language: "ru", textSize: .accessibilityExtraExtraExtraLarge, dark: true)
        let create = app.buttons[A11y.onboardingCreate]
        let restore = app.buttons[A11y.onboardingRestore]
        require(restore)
        scrollTo(create, in: app)
        XCTAssertTrue(create.isHittable)
        XCTAssertGreaterThan(create.frame.height, 100)
        scrollTo(restore, in: app)
        capture("Welcome-Russian-AX-Dark")
        XCTAssertTrue(restore.isHittable)
        XCTAssertLessThanOrEqual(create.frame.maxY, restore.frame.minY)
        XCTAssertGreaterThan(restore.frame.height, 90)
        tap(restore)
        let cloud = app.buttons[A11y.onboardingRestoreCloud]
        let file = app.buttons[A11y.onboardingRestoreFile]
        require(cloud)
        scrollTo(file, in: app)
        capture("Restore-Russian-AX-Dark")
        XCTAssertLessThanOrEqual(cloud.frame.maxY, file.frame.minY)
        tap(file)
        require(app.secureTextFields[A11y.importPassword])
        capture("Import-Russian-AX-Dark")
    }

    func testDarkLargeTextCodesAndKeyboardLeaveControlsReachable() {
        var account = sample
        account.tags = ["Work"]
        let app = launchApp(seedPassword: password, accounts: [account], biometrics: .success,
                            language: "ru", textSize: .accessibilityExtraExtraExtraLarge, dark: true, reduceMotion: true)
        let add = app.buttons[A11y.listAdd].firstMatch
        require(add, timeout: 12)
        let settings = app.buttons[A11y.listPreferences]
        let search = id(A11y.dockSearch, in: app)
        let timer = id(A11y.liveCyclePill, in: app)
        let reminder = app.buttons[A11y.listBackup]
        require(reminder)
        capture("List-Russian-AX-Dark")
        let dismiss = app.buttons[A11y.listBackupDismiss]
        let row = app.otherElements[A11y.row(account.issuer, account.name)]
        require(row)
        XCTAssertTrue(dismiss.isHittable)
        XCTAssertGreaterThanOrEqual(dismiss.frame.width, 44)
        XCTAssertGreaterThanOrEqual(dismiss.frame.height, 44)
        XCTAssertLessThanOrEqual(dismiss.frame.maxY, row.frame.minY)
        XCTAssertLessThanOrEqual(row.frame.maxY, search.frame.minY)
        XCTAssertTrue(app.buttons[A11y.code(account.issuer, account.name)].isHittable)
        XCTAssertTrue(settings.isHittable && add.isHittable && search.isHittable)
        XCTAssertTrue(app.frame.contains(settings.frame))
        XCTAssertTrue(app.frame.contains(timer.frame))
        XCTAssertFalse(settings.frame.intersects(timer.frame))
        let title = app.staticTexts["Open2FA"].firstMatch
        require(title)
        XCTAssertLessThan(title.frame.height, 80, "The brand should fit on one line")
        XCTAssertLessThanOrEqual(title.frame.maxX, timer.frame.minX)
        XCTAssertGreaterThan(app.buttons[A11y.filterPill("Work")].frame.height, 44)
        XCTAssertLessThanOrEqual(search.frame.maxX, add.frame.minX)
        tap(search)
        search.typeText("nothing")
        let keyboard = app.keyboards.firstMatch
        require(keyboard)
        let noMatches = app.staticTexts["Нет совпадений"].firstMatch
        require(noMatches)
        XCTAssertFalse(reminder.exists)
        XCTAssertFalse(app.buttons[A11y.resetFilters].exists)
        capture("Search-Russian-AX-Dark")
        XCTAssertLessThanOrEqual(noMatches.frame.maxY, search.frame.minY)
        XCTAssertLessThanOrEqual(add.frame.maxY, keyboard.frame.minY)
        XCTAssertGreaterThanOrEqual(search.frame.minY, settings.frame.maxY)
        XCTAssertLessThanOrEqual(search.frame.maxY, keyboard.frame.minY)
        tap(app.buttons["Очистить поиск"])
        require(reminder)
        XCTAssertFalse(noMatches.exists)
        search.typeText("\n")
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        tap(dismiss)
        XCTAssertTrue(reminder.waitForNonExistence(timeout: 4))
        XCTAssertTrue(row.isHittable)
        tap(add)
        require(app.buttons[A11y.addSheetManual])
    }

    func testLargeTypeRecoveryAndBiometricFallback() {
        let recovery = launchApp(defaults: ["alreadyInited": true], textSize: .accessibilityExtraExtraExtraLarge)
        require(id(A11y.loginRecovery, in: recovery))
        let retry = recovery.buttons["Retry"]
        scrollAndTap(retry, in: recovery)
        require(recovery.staticTexts["Vault needs recovery"])
        capture("Recovery-AX")
        recovery.terminate()

        let biometric = launchApp(seedPassword: password, accounts: [sample], biometrics: .failure,
                                  language: "ru", textSize: .accessibilityExtraExtraExtraLarge)
        let fallback = biometric.buttons[A11y.loginSwitchToPassword]
        require(fallback, timeout: 12)
        let unlock = biometric.buttons[A11y.loginBiometricRetry]
        let badge = id(A11y.loginVaultBadge, in: biometric)
        require(badge)
        capture("Unlock-Russian-AX")
        let visible = biometric.frame.insetBy(dx: 14, dy: 8)
        XCTAssertTrue(visible.contains(fallback.frame), "Password fallback should fit without scrolling")
        XCTAssertTrue(visible.contains(badge.frame))
        XCTAssertEqual(badge.label, "Аккаунтов — 1 · AES-256")
        XCTAssertLessThanOrEqual(badge.frame.maxY, unlock.frame.minY)
        XCTAssertLessThanOrEqual(unlock.frame.height, fallback.frame.height + 2)
        XCTAssertLessThanOrEqual(unlock.frame.maxY, fallback.frame.minY)
        XCTAssertTrue(unlock.label.contains("Разблокировать с Face ID"))
        XCTAssertTrue(unlock.isHittable && fallback.isHittable)
        tap(fallback)
        require(biometric.secureTextFields[A11y.loginPassword])
    }

    func testScannerLegibilityOnBrightAndDarkBackgrounds() throws {
        for opaque in [false, true] {
            let app = launchApp(seedPassword: password, biometrics: .success, reduceTransparency: opaque,
                                camera: "splitExposure")
            require(app.buttons[A11y.listAdd], timeout: 15)
            selectAddMethod(A11y.addSheetScanQR, in: app)
            let hint = app.staticTexts["Point the camera at a QR code"]
            let close = app.buttons[A11y.scannerClose]
            let light = app.buttons[A11y.scannerTorch]
            let photos = app.buttons["From Photos"]
            let manual = app.buttons["Manual"]
            require(hint)
            require(light)
            capture(opaque ? "Scanner-Reduced-Transparency" : "Scanner-Split-Exposure")
            // Prove both halves of the fixture are visible inside the cutout.
            let screen = try XCTUnwrap(app.screenshot().image.cgImage)
            XCTAssertGreaterThan(try sampledRGB(screen, at: 0.4)[0], 235)
            XCTAssertLessThan(try sampledRGB(screen, at: 0.6)[0], 20)
            try assertScannerGuide(screen, screenWidth: app.frame.width)
            XCTAssertEqual(photos.frame.height, manual.frame.height, accuracy: 1)
            XCTAssertEqual(photos.frame.midY, manual.frame.midY, accuracy: 1)
            for (button, ratio) in [(close, 3.0), (light, 3), (photos, 4.5), (manual, 4.5)] {
                require(button)
                XCTAssertTrue(button.isHittable)
                try assertRenderedContrast(button, minimum: ratio)
            }
            try assertRenderedContrast(hint, minimum: 4.5, checkBothSides: true)
            tap(close)
            require(app.buttons[A11y.addSheetManual])
            app.terminate()
        }
    }

    private func openLargeTextScanner() -> XCUIApplication {
        let app = launchApp(seedPassword: password, biometrics: .success, language: "ru",
                            textSize: .accessibilityExtraExtraExtraLarge, camera: "readyWithTorch")
        require(app.buttons[A11y.listAdd], timeout: 12)
        selectAddMethod(A11y.addSheetScanQR, in: app)
        require(app.buttons[A11y.scannerTorch])
        return app
    }

    func testLargeTextScannerControlsAndTorchAfterPhotos() {
        let app = openLargeTextScanner()
        let light = app.buttons[A11y.scannerTorch]
        let manual = app.buttons["Вручную"]
        let photos = app.buttons["Из фото"]
        capture("Scanner-AX")
        for button in [light, app.buttons[A11y.scannerClose], manual, photos] {
            require(button)
            XCTAssertTrue(button.isHittable)
            XCTAssertTrue(app.frame.contains(button.frame))
        }
        let hint = app.staticTexts["Наведите камеру на QR-код"]
        require(hint)
        XCTAssertGreaterThan(hint.frame.minY - light.frame.maxY, 170)
        XCTAssertLessThanOrEqual(hint.frame.maxY, photos.frame.minY)
        XCTAssertLessThanOrEqual(photos.frame.maxY, manual.frame.minY)
        XCTAssertLessThan(photos.frame.height, 100)
        XCTAssertLessThan(manual.frame.height, 100)
        XCTAssertFalse(light.isSelected)
        tap(light)
        XCTAssertTrue(light.isSelected)
        tap(photos)
        cancelSystemPhotoPicker(in: app)
        require(light)
        XCTAssertFalse(light.isSelected)
        tap(manual)
        require(app.textFields[A11y.addName])
        XCTAssertFalse(light.exists)
    }

    func testLargeTextScannerControlsInLandscape() {
        let app = openLargeTextScanner()
        let light = app.buttons[A11y.scannerTorch]
        let manual = app.buttons["Вручную"]
        let photos = app.buttons["Из фото"]
        let hint = app.staticTexts["Наведите камеру на QR-код"]
        require(hint)
        rotateForTest(.landscapeLeft)
        XCTAssertTrue(hint.waitForNonExistence(timeout: 5))
        capture("Scanner-Landscape-AX")
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        XCTAssertLessThanOrEqual(photos.frame.maxX, manual.frame.minX)
        XCTAssertGreaterThan(manual.frame.minY - light.frame.maxY, 120)
        for button in [light, app.buttons[A11y.scannerClose], photos, manual] {
            XCTAssertTrue(button.isHittable)
            XCTAssertTrue(app.frame.contains(button.frame))
        }
        tap(light)
        XCTAssertTrue(light.isSelected)
        tap(manual)
        require(app.textFields[A11y.addName])
        XCTAssertFalse(light.exists)
    }

    func testLargestTypeImportCanVerifyAccountNameBeforeSaving() {
        let account = "engineering.team@work.test"
        let uri = "otpauth://totp/Server:\(account)?issuer=Server&secret=JBSWY3DPEHPK3PXP&digits=8&period=60&algorithm=SHA512"
        let app = launchApp(seedPassword: password, biometrics: .success, textSize: .accessibilityExtraExtraExtraLarge, clipboard: uri)
        require(app.buttons[A11y.listAdd], timeout: 12)
        selectAddMethod(A11y.addSheetClipboard, in: app)
        let name = app.staticTexts[account].firstMatch
        require(name)
        capture("Confirm-Identity-AX")
        XCTAssertGreaterThan(name.frame.height, 85)
        XCTAssertTrue(app.frame.minX <= name.frame.minX && name.frame.maxX <= app.frame.maxX)
        let parameters = app.staticTexts["TOTP · SHA512 · 8 digits · 60 s"].firstMatch
        scrollTo(parameters, in: app)
        require(parameters)
        capture("Confirm-Parameters-AX")
        XCTAssertGreaterThan(parameters.frame.height, 85)
        XCTAssertLessThanOrEqual(app.staticTexts["Parameters"].frame.maxY, parameters.frame.minY)
        scrollAndTap(app.buttons[A11y.addSave], in: app)
        let code = app.buttons[A11y.code("Server", account)]
        require(code)
        XCTAssertEqual((code.value as? String)?.filter(\.isNumber).count, 8)
    }

    func testLargestTypeManualEntryKeepsLongAccountDistinguishable() {
        let account = "engineering.team@work.test"
        let uri = "otpauth://hotp/Acme:\(account)?issuer=Acme&secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&counter=1"
        let app = launchApp(seedPassword: password, biometrics: .success, textSize: .accessibilityExtraExtraExtraLarge, clipboard: uri)
        let dismiss = app.buttons[A11y.listBackupDismiss]
        require(dismiss, timeout: 12)
        scrollAndTap(dismiss, in: app)
        tap(app.buttons[A11y.listAdd])
        let manual = app.buttons[A11y.addSheetManual]
        require(manual)
        XCTAssertLessThan(app.buttons["Close"].frame.minY, app.frame.height / 3)
        scrollAndTap(manual, in: app)
        let paste = app.buttons[A11y.addPaste]
        require(paste)
        let hotp = app.buttons["HOTP"].firstMatch
        let steam = app.buttons["Steam Guard"].firstMatch
        XCTAssertLessThanOrEqual(hotp.frame.maxY, steam.frame.minY)
        scrollAndTap(paste, in: app)
        let save = app.buttons[A11y.addSubmit]
        XCTAssertTrue(save.isEnabled)
        let preview = id(A11y.addLivePreview, in: app)
        scrollTo(preview, in: app)
        capture("Manual-Counter-AX")
        XCTAssertTrue(preview.isHittable)
        XCTAssertTrue(preview.label.contains("287 082"))
        tap(save)
        let code = app.buttons[A11y.code("Acme", account)]
        require(code)
        capture("Long-Name-AX")
        XCTAssertTrue(code.label.contains(account))
        XCTAssertEqual(code.value as? String, "2 8 7 0 8 2")
        XCTAssertGreaterThan(code.frame.height, 150, "The full account should wrap instead of truncating")
        let next = app.buttons[A11y.advanceHOTP]
        XCTAssertLessThanOrEqual(code.frame.maxY, next.frame.minY)
        scrollAndTap(next, in: app)
        XCTAssertEqual(code.value as? String, "3 5 9 1 5 2")
    }

    func testTimerChangesCodeWithoutMovingNeighbors() throws {
        let account = SeedAccount(name: "fast", issuer: "Time", secret: sample.secret, period: 4)
        let app = openVault([account, sample])
        let code = app.buttons[A11y.code("Time", "fast")]
        let other = app.otherElements[A11y.row(sample.issuer, sample.name)]
        require(code)
        require(other)
        let original = try XCTUnwrap(code.value as? String).prefix(11)
        let y = other.frame.minY
        let changed = NSPredicate(format: "NOT (value BEGINSWITH %@)", String(original))
        let newInterval = XCTNSPredicateExpectation(predicate: changed, object: code)
        wait(for: [newInterval], timeout: 7)
        XCTAssertEqual((code.value as? String)?.prefix(11).filter(\.isNumber).count, 6)
        XCTAssertEqual(other.frame.minY, y, accuracy: 1)
    }

    func testPreferredTextSizeEnlargesCodesInDetailsAndConfirmation() {
        let secret = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
        let account = SeedAccount(name: "alice", issuer: "Alpha", secret: secret, type: "hotp", counter: 1)
        // The list remains in the accessibility tree behind the sheet.
        // Use a different known counter so only the preview can match.
        let link = "otpauth://hotp/Acme:bob?secret=\(secret)&issuer=Acme&counter=3"
        func measure(_ size: UIContentSizeCategory, suffix: String) -> (detail: CGFloat, preview: CGFloat) {
            let app = launchApp(seedPassword: password, accounts: [account], biometrics: .success,
                                textSize: size, clipboard: link)
            defer { app.terminate() }
            require(app.buttons[A11y.listBackupDismiss], timeout: 12)
            scrollAndTap(app.buttons[A11y.listBackupDismiss], in: app)
            details(account, in: app)
            let code = id(A11y.detailCode, in: app)
            require(code)
            scrollTo(code, in: app)
            XCTAssertEqual(code.value as? String, "2 8 7 0 8 2")
            XCTAssertTrue(app.frame.contains(code.frame))
            let height = code.frame.height
            capture("Code-Details-" + suffix)
            goBack(app)
            selectAddMethod(A11y.addSheetClipboard, in: app)
            requireExpandedForm("Confirm Account", in: app)
            let preview = app.staticTexts["969 429"]
            require(preview)
            scrollTo(preview, in: app)
            XCTAssertTrue(app.frame.contains(preview.frame))
            capture("Code-Confirmation-" + suffix)
            return (height, preview.frame.height)
        }
        let normal = measure(.large, suffix: "Normal")
        let enlarged = measure(.accessibilityExtraExtraExtraLarge, suffix: "AX")
        XCTAssertGreaterThan(enlarged.detail, normal.detail * 1.1)
        XCTAssertGreaterThan(enlarged.preview, normal.preview * 1.1)
    }

    func testLargeTypePreviewAndCopyPreserveRowHeight() {
        checkPreviewAndCopy(size: .accessibilityExtraExtraExtraLarge, suffix: "AX")
    }

    func testLargestStandardTypePreviewAndCopyPreserveRowHeight() {
        checkPreviewAndCopy(size: .extraExtraExtraLarge, suffix: "XXXL")
    }

    private func checkPreviewAndCopy(size: UIContentSizeCategory, suffix: String) {
        let first = SeedAccount(name: "alice", issuer: "Alpha", secret: sample.secret, period: 10)
        let second = SeedAccount(name: "bob", issuer: "Beta", secret: sample.secret, period: 10)
        let app = launchApp(seedPassword: password, accounts: [first, second], biometrics: .success,
                            textSize: size)
        require(app.buttons[A11y.listBackupDismiss], timeout: 12)
        scrollAndTap(app.buttons[A11y.listBackupDismiss], in: app)
        let row = app.otherElements[A11y.row(first.issuer, first.name)]
        let code = app.buttons[A11y.code(first.issuer, first.name)]
        let timer = id(A11y.liveCyclePill, in: app)
        require(row)
        require(timer)
        waitForPreview(false, timer: timer)
        let normalHeight = row.frame.height
        capture("Row-BeforePreview-" + suffix)
        waitForPreview(true, timer: timer)
        capture("Row-Preview-" + suffix)
        XCTAssertEqual(row.frame.height, normalHeight, accuracy: 1)
        tap(code)
        require(app.descendants(matching: .any)[A11y.copiedToast].firstMatch)
        capture("Row-Copied-" + suffix)
        XCTAssertEqual(row.frame.height, normalHeight, accuracy: 1)
    }

    func testCopyingTwoAccountsInSuccessionLeavesOnlyTheLastCodeOnTheClipboard() {
        let secret = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
        let first = SeedAccount(name: "alice", issuer: "Alpha", secret: secret, type: "hotp")
        let second = SeedAccount(name: "bob", issuer: "Beta", secret: secret, type: "hotp", counter: 1)
        let app = openVault([first, second])
        tap(app.buttons[A11y.listBackupDismiss])
        let a = app.buttons[A11y.code(first.issuer, first.name)]
        let b = app.buttons[A11y.code(second.issuer, second.name)]
        let row = app.otherElements[A11y.row(second.issuer, second.name)]
        require(a)
        require(b)
        let y = row.frame.minY
        let dock = app.buttons[A11y.listAdd]
        let position = dock.frame
        let toast = app.descendants(matching: .any).matching(identifier: A11y.copiedToast)
        a.tap()
        // Tap the upper part of the digits' 44pt target on the right, outside
        // the text bounds and separate from the button to advance HOTP.
        row.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -32, dy: -18)).tap()
        require(toast.firstMatch)
        XCTAssertEqual(toast.count, 1)
        XCTAssertEqual(row.frame.minY, y, accuracy: 1)
        XCTAssertEqual(dock.frame, position)
        XCTAssertTrue(toast.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: A11y.advanceHOTP).count, 2)
        XCTAssertEqual(a.value as? String, "7 5 5 2 2 4")
        XCTAssertEqual(b.value as? String, "2 8 7 0 8 2")
        assertSearchPaste("287082", in: app)
    }

    func testLargeVaultSearchOnlyAdvancesTheMatchingCounter() {
        // The last two records start with identical codes and are outside the
        // first screen. A reused row must still act on the right account.
        let accounts = (1...120).map { number in
            SeedAccount(name: "user\(number)", issuer: "Mail", secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                        type: number > 118 ? "hotp" : "totp", tags: number == 120 ? ["Archive"] : [])
        }
        let app = openVault(accounts)
        let search = id(A11y.dockSearch, in: app)
        let keyboard = app.keyboards.firstMatch
        let clear = app.buttons["Clear search"]
        let first = id(A11y.code("Mail", "user1"), in: app)
        let last = id(A11y.code("Mail", "user120"), in: app)
        let neighbor = id(A11y.code("Mail", "user119"), in: app)
        require(first)
        tap(search)
        search.typeText("user120")
        require(last)
        XCTAssertFalse(first.exists)
        XCTAssertFalse(neighbor.exists)
        XCTAssertEqual(last.value as? String, "7 5 5 2 2 4")
        let advance = app.buttons[A11y.advanceHOTP]
        require(keyboard)
        XCTAssertLessThanOrEqual(advance.frame.maxY, keyboard.frame.minY)
        tap(advance)
        XCTAssertEqual(last.value as? String, "2 8 7 0 8 2")
        XCTAssertFalse(id(A11y.copiedToast, in: app).exists)
        tap(clear)
        require(first)
        if !keyboard.exists { tap(search) }
        search.typeText("user119")
        require(neighbor)
        XCTAssertEqual(neighbor.value as? String, "7 5 5 2 2 4")
        tap(clear)
        if !keyboard.exists { tap(search) }
        search.typeText("archive")
        require(last)
        XCTAssertFalse(neighbor.exists)
        XCTAssertEqual(last.value as? String, "2 8 7 0 8 2")
    }

    func testReturningFromSettingsKeepsSearchAndClearAboveTheKeyboard() {
        let other = SeedAccount(name: "bob", issuer: "Beta", secret: sample.secret, period: 60)
        let app = openVault([sample, other])
        let search = id(A11y.dockSearch, in: app)
        let clear = app.buttons["Clear search"]
        let keyboard = app.keyboards.firstMatch
        let second = app.otherElements[A11y.row(other.issuer, other.name)]
        require(second)
        let gear = app.buttons[A11y.listPreferences]
        let rightEdge = gear.frame.maxX
        let timer = id(A11y.liveCyclePill, in: app)
        XCTAssertFalse(timer.exists)
        require(search)
        search.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 0, dy: -18)).tap()
        require(keyboard)
        search.typeText(sample.name)
        XCTAssertFalse(second.exists)
        // Filtering out the different period inserts a shared countdown. The
        // gear's accessibility frame must stay on the visible button.
        require(timer)
        XCTAssertEqual(gear.frame.maxX, rightEdge, accuracy: 1)
        XCTAssertLessThanOrEqual(timer.frame.maxX, gear.frame.minX)
        settings(app)
        goBack(app)
        require(search)
        capture("Search-AfterSettings")
        XCTAssertEqual(search.value as? String, sample.name)
        if keyboard.exists {
            XCTAssertLessThanOrEqual(search.frame.maxY, keyboard.frame.minY)
            XCTAssertLessThanOrEqual(clear.frame.maxY, keyboard.frame.minY)
        }
        tap(clear)
        require(second)
        XCTAssertFalse(timer.exists)
        XCTAssertEqual(gear.frame.maxX, rightEdge, accuracy: 1)
    }

    func testCountdownWidthStaysStableAcrossDigitChange() {
        let short = SeedAccount(name: "short", issuer: "Clock", secret: sample.secret, period: 12)
        let app = openVault([short])
        let pill = id(A11y.liveCyclePill, in: app)
        require(pill)
        let width = pill.frame.width
        let title = app.staticTexts["Open2FA"].firstMatch
        let titleFrame = title.frame
        for pattern in ["^1[0-2] .*", "^[1-9] .*"] {
            let time = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value MATCHES %@", pattern), object: pill)
            XCTAssertEqual(XCTWaiter.wait(for: [time], timeout: 14), .completed, "Countdown did not advance")
            XCTAssertEqual(pill.frame.width, width, accuracy: 1)
            XCTAssertEqual(title.frame, titleFrame)
        }
    }

    func testReduceTransparencyRendersOpaqueHeaderAndDockInBothAppearances() throws {
        for dark in [false, true] {
            let app = launchApp(seedPassword: password, accounts: [sample], biometrics: .success,
                                dark: dark, reduceTransparency: true)
            let add = app.buttons[A11y.listAdd]
            let settings = app.buttons[A11y.listPreferences]
            require(add, timeout: 12)
            require(settings)
            capture(dark ? "Opaque-Dark" : "Opaque-Light")
            for button in [settings, add] {
                XCTAssertTrue(button.isHittable)
                try assertOpaqueSurface(button, dark: dark)
            }
            tap(add)
            require(app.buttons[A11y.addSheetManual])
            tap(app.buttons["Close"])
            tap(settings)
            require(app.buttons[A11y.prefsTimeout])
            app.terminate()
        }
    }

    func testCopyFeedbackDoesNotMoveDockAndClearsWithReducedMotion() {
        var account = sample
        account.type = "hotp"
        let app = launchApp(seedPassword: password, accounts: [account], biometrics: .success,
                            dark: true, reduceMotion: true)
        let code = app.buttons[A11y.code(account.issuer, account.name)]
        require(code, timeout: 12)
        let dock = app.buttons[A11y.listAdd]
        let y = dock.frame.midY
        let next = app.buttons[A11y.advanceHOTP]
        let toast = app.descendants(matching: .any)[A11y.copiedToast].firstMatch
        let row = app.otherElements[A11y.row(account.issuer, account.name)]
        let height = row.frame.height
        XCTAssertGreaterThanOrEqual(code.frame.height, 44)
        XCTAssertGreaterThanOrEqual(app.buttons[A11y.listBackupDismiss].frame.height, 44)
        tap(code)
        require(toast)
        XCTAssertEqual(row.frame.height, height, accuracy: 1)
        capture("Copy-Dark-ReducedMotion")
        XCTAssertLessThanOrEqual(toast.frame.maxY, dock.frame.minY)
        XCTAssertEqual(dock.frame.midY, y, accuracy: 1)
        XCTAssertTrue(toast.waitForNonExistence(timeout: 5))
        require(next)
        XCTAssertTrue(next.isHittable)
        XCTAssertEqual(row.frame.height, height, accuracy: 1)
        XCTAssertEqual(dock.frame.midY, y, accuracy: 1)
    }

    private func assertFullCopyLabel(_ bounds: CGRect, in card: CGRect, padding: CGFloat,
                                     file: StaticString = #filePath, line: UInt = #line) {
        // A truncated SwiftUI label still exposes its full title. Compare the
        // rendered width with the text at the test's largest accessibility size.
        let traits = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        let size = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits).pointSize
        let font = UIFont.systemFont(ofSize: size, weight: .semibold)
        let needed = ("Скопировано" as NSString).size(withAttributes: [.font: font])
        XCTAssertGreaterThanOrEqual(bounds.width, min(needed.width, card.width - 2 * padding) * 0.95,
                                    file: file, line: line)
        XCTAssertTrue(card.insetBy(dx: -1, dy: -1).contains(bounds), file: file, line: line)
    }

    func testMaximumPeriodLeavesRoomForTitleAndCopyFeedbackAtLargestTextSize() async throws {
        let account = SeedAccount(name: "alice", issuer: "Alpha", secret: sample.secret, period: 300)
        let app = launchApp(seedPassword: password, accounts: [account], biometrics: .success,
                            language: "ru", textSize: .accessibilityExtraExtraExtraLarge)
        let code = app.buttons[A11y.code("Alpha", "alice")]
        require(code, timeout: 12)
        tap(app.buttons[A11y.listBackupDismiss])
        let title = app.staticTexts["Open2FA"].firstMatch.frame
        let timer = id(A11y.liveCyclePill, in: app)
        let card = app.otherElements[A11y.row("Alpha", "alice")].frame
        let status = app.staticTexts["Скопировано"].firstMatch
        let toast = id(A11y.copiedToast, in: app)
        // Copy midway through a second, far enough from the OTP rollover for
        // the clipboard and the toolbar to be counting down to the same date.
        let ready = try await waitUntil(timeout: .seconds(8)) {
            let elapsed = Date.now.timeIntervalSince1970.truncatingRemainder(dividingBy: 300)
            return elapsed < 295 && (0.18...0.46).contains(elapsed.truncatingRemainder(dividingBy: 1))
        }
        XCTAssertTrue(ready)
        let initial = try XCTUnwrap(timer.value as? String)
        tap(code)
        let bounds = status.frame
        require(toast)
        let ticked = try await waitUntil(timeout: .seconds(1.5)) {
            timer.value as? String != initial && Date.now.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) > 0.1
        }
        XCTAssertTrue(ticked)
        let screen = try app.snapshot()
        capture("Three-Digit-Countdown-AX")
        // Even at SE width the app name fits in a single line at 24 pt.
        let minimum = ("Open2FA" as NSString).size(withAttributes: [.font: UIFont.boldSystemFont(ofSize: 24)])
        XCTAssertGreaterThanOrEqual(title.width, minimum.width - 1)
        XCTAssertLessThanOrEqual(title.maxX, timer.frame.minX)
        XCTAssertLessThanOrEqual(timer.frame.maxX, app.buttons[A11y.listPreferences].frame.minX)
        assertFullCopyLabel(bounds, in: card, padding: 16)
        XCTAssertLessThanOrEqual(card.maxY, toast.frame.minY)

        let seconds = try XCTUnwrap(find(A11y.liveCyclePill, in: screen)?.value as? String).filter(\.isNumber)
        let message = try XCTUnwrap(find(A11y.copiedToast, in: screen)).label
        XCTAssertFalse(seconds.isEmpty)
        XCTAssertEqual(message.filter(\.isNumber), seconds, "The clipboard and the OTP expire together")
    }

    /// The toast moves up from outside the screen. Its accessibility tree
    /// can be available several frames before the spring finishes moving.
    private func settledCopyFeedback(_ toast: XCUIElement, in app: XCUIApplication,
                                     file: StaticString = #filePath, line: UInt = #line) async throws -> CGRect {
        require(toast, file: file, line: line)
        let viewport = app.frame
        var previous = CGRect.null
        let settled = try await waitUntil(timeout: .seconds(1.5)) {
            guard toast.exists else { return false }
            let frame = toast.frame
            defer { previous = frame }
            return !frame.isEmpty && viewport.contains(frame) && frame == previous
        }
        XCTAssertTrue(settled, "Copy feedback \(previous) did not settle inside \(viewport)", file: file, line: line)
        return previous
    }

    func testLastAccountStaysAboveCopyFeedbackAtLargestTextSize() async throws {
        let accounts = (1...12).map { number in
            SeedAccount(name: "user\(number)", issuer: "Mail", secret: sample.secret, type: "hotp")
        }
        let app = launchApp(seedPassword: password, accounts: accounts, biometrics: .success,
                            language: "ru", textSize: .accessibilityExtraExtraExtraLarge)
        require(app.buttons[A11y.listAdd].firstMatch, timeout: 12)
        let last = app.otherElements[A11y.row("Mail", "user12")]
        let code = id(A11y.code("Mail", "user12"), in: app)
        for _ in 0..<8 {
            if code.exists && code.isHittable { break }
            app.swipeUp()
        }
        // Finish the scroll even if only part of the last row was on screen.
        app.swipeUp()
        require(last)
        let rect = last.frame
        let toast = id(A11y.copiedToast, in: app)
        let copied = last.staticTexts["Скопировано"].firstMatch
        tap(code)
        if UIDevice.current.userInterfaceIdiom == .pad {
            assertFullCopyLabel(copied.frame, in: rect, padding: 14)
        }
        let feedback = try await settledCopyFeedback(toast, in: app)
        XCTAssertLessThanOrEqual(last.frame.maxY, feedback.minY)
        XCTAssertEqual(last.frame.minY, rect.minY, accuracy: 2)
        capture("LastRow-Copied-AX")
        XCTAssertTrue(toast.waitForNonExistence(timeout: 5))
        XCTAssertEqual(last.frame.minY, rect.minY, accuracy: 2)
    }

    func testCopyFromSearchKeepsMatchedAccountAndFeedbackVisibleAtLargestTextSize() async throws {
        let account = SeedAccount(name: "alice", issuer: "Alpha", secret: sample.secret, type: "hotp")
        let app = launchApp(seedPassword: password, accounts: [account], biometrics: .success,
                            language: "ru", textSize: .accessibilityExtraExtraExtraLarge)
        let search = id(A11y.dockSearch, in: app)
        require(search, timeout: 12)
        tap(search)
        search.typeText("alice")
        require(app.keyboards.firstMatch)
        let code = app.buttons[A11y.code("Alpha", "alice")]
        let toast = id(A11y.copiedToast, in: app)
        require(code)
        capture("Matched-Account-AX")
        tap(code)
        require(toast)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        let feedback = try await settledCopyFeedback(toast, in: app)
        capture("Matched-Account-Copied-AX")
        let row = app.otherElements[A11y.row("Alpha", "alice")]
        XCTAssertLessThanOrEqual(row.frame.maxY, feedback.minY)
        XCTAssertLessThanOrEqual(feedback.maxY, search.frame.minY)
        XCTAssertEqual(search.value as? String, "alice")
        XCTAssertTrue(toast.waitForNonExistence(timeout: 5))
        XCTAssertTrue(code.isHittable)
        XCTAssertTrue(search.isHittable)
    }

    func testSwipeDeleteLastSearchResultAndAddAnother() {
        let app = openVault([sample])
        let search = id(A11y.dockSearch, in: app)
        tap(search)
        search.typeText(sample.name + "\n")
        let row = app.otherElements[A11y.row(sample.issuer, sample.name)]
        require(row)
        row.swipeLeft()
        tap(app.buttons["Delete"])
        dismissAlert(button: "Cancel", in: app)
        require(row)
        row.swipeLeft()
        tap(app.buttons["Delete"])
        dismissAlert(button: "Delete", in: app)
        require(id(A11y.listEmpty, in: app))
        XCTAssertFalse(app.buttons["Clear search"].exists)
        selectAddMethod(A11y.addSheetManual, in: app)
        typeSecure("new", into: app.textFields[A11y.addName])
        typeSecure(sample.secret, into: app.textFields[A11y.addSecret])
        tap(app.buttons[A11y.addSubmit])
        require(app.otherElements[A11y.row("", "new")])
        XCTAssertFalse(app.buttons[A11y.resetFilters].exists)
    }

    func testTimeoutLocalizationInRussian() {
        let app = launchApp(seedPassword: password, biometrics: .success, language: "ru")
        settings(app)
        let row = app.buttons[A11y.prefsTimeout]
        XCTAssertTrue(row.label.contains("1 мин."))
        tap(row)
        let short = app.buttons[A11y.timeout(15)]
        require(short)
        XCTAssertTrue(short.label.contains("15 сек."))
        tap(short)
        goBack(app)
        require(row)
        XCTAssertTrue(row.label.contains("15 сек."))
    }

    private func audit(_ app: XCUIApplication, inputs: [String: String] = [:],
                       expiringRow: Bool = false, dynamicType: Bool = false) throws {
        continueAfterFailure = true
        defer { continueAfterFailure = false }
        var types: XCUIAccessibilityAuditType = [.sufficientElementDescription, .trait, .textClipped,
                                                 .contrast, .hitRegion, .elementDetection]
        // The system caps navigation-bar text buttons. Audit Dynamic Type on
        // screens without those buttons and measure large-text forms separately.
        if dynamicType { types.insert(.dynamicType) }
        try app.performAccessibilityAudit(for: types) { issue in
            if passesRenderedContrastCheck(issue, manualEntry: inputs[A11y.addSecret] != nil,
                                           expiringRow: expiringRow) { return true }
            if fitsRenderedInput(issue, values: inputs) { return true }
            if let element = issue.element {
                print("Audit \(issue.compactDescription) \(element.elementType) \(element.identifier) \(element.label) \(element.frame)")
            } else {
                print("Audit \(issue.detailedDescription)")
            }
            return false
        }
    }

    private func auditSheet(_ app: XCUIApplication, toolbarButton: XCUIElement, inputs: [String: String] = [:]) throws {
        // A medium presentation is scaled by UIKit. Check interaction there,
        // then expand to native scale for text metrics and rendered contrast.
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion])
        if toolbarButton.frame.minY > app.frame.height / 3 {
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let start = origin.withOffset(CGVector(dx: app.frame.midX, dy: toolbarButton.frame.midY))
            let end = origin.withOffset(CGVector(dx: app.frame.midX, dy: 70))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        XCTAssertLessThan(toolbarButton.frame.minY, app.frame.height / 3)
        try audit(app, inputs: inputs)
    }

    private func dismissKeyboardForAudit(_ app: XCUIApplication) {
        // The native audit samples even controls occluded by the keyboard.
        let keyboard = app.keyboards.firstMatch
        guard keyboard.exists else { return }
        let point = app.coordinate(withNormalizedOffset: .zero)
        let x = app.frame.width / 2
        let start = point.withOffset(CGVector(dx: x, dy: keyboard.frame.minY - 80))
        let end = point.withOffset(CGVector(dx: x, dy: app.frame.height - 18))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 3))
    }

    func testAccessibilityAuditOfWelcomeAndRestoreChoices() throws {
        let app = launchApp()
        require(app.buttons[A11y.onboardingRestore])
        XCTAssertGreaterThanOrEqual(app.buttons[A11y.onboardingRestore].frame.height, 44)
        func principle(_ title: String, _ detail: String) -> XCUIElement {
            let both = NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", title, detail)
            return app.descendants(matching: .any).matching(both).firstMatch
        }
        require(principle("AES-256 encryption", "Your keys stay encrypted on device and in transit"))
        require(principle("Open source", "Transparent cryptography with zero tracking"))
        // The last paragraph can straddle the scroll view's lower edge on SE.
        let last = principle("iCloud & portability", "Optional encrypted sync and .o2fa backups")
        let create = app.buttons[A11y.onboardingCreate]
        if !last.exists || last.frame.maxY > create.frame.minY - 8 {
            app.scrollViews.firstMatch.swipeUp()
        }
        require(last)
        XCTAssertLessThanOrEqual(last.frame.maxY, create.frame.minY)
        try audit(app)
        tap(app.buttons[A11y.onboardingRestore])
        require(app.buttons[A11y.onboardingRestoreCloud])
        try auditSheet(app, toolbarButton: app.buttons["Close"])
        tap(app.buttons["Close"])
        tap(app.buttons[A11y.onboardingCreate])
        require(app.secureTextFields[A11y.loginPassword])
        XCTAssertFalse(app.buttons[A11y.onboardingContinue].isEnabled)
        typeSecure(password, into: app.secureTextFields[A11y.loginPassword])
        typeSecure(password, into: app.secureTextFields[A11y.loginConfirm])
        XCTAssertTrue(app.buttons[A11y.onboardingContinue].isEnabled)
        dismissKeyboardForAudit(app)
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion])
        for field in [A11y.loginPassword, A11y.loginConfirm] {
            let secure = app.secureTextFields[field]
            XCTAssertFalse(secure.label.isEmpty)
            XCTAssertGreaterThan(secure.frame.height, 43)
            scrollAndTap(app.buttons["Show password"].firstMatch, in: app)
            let revealed = app.textFields[field]
            require(revealed)
            XCTAssertEqual(revealed.value as? String, password)
        }
        try audit(app, inputs: [A11y.loginPassword: password, A11y.loginConfirm: password])
    }

    func testAccessibilityAuditOfAddMethodsAndManualEntry() throws {
        let app = openVault(clipboard: sample.secret)
        tap(app.buttons[A11y.listAdd])
        require(app.buttons[A11y.addSheetClipboard])
        XCTAssertGreaterThanOrEqual(app.buttons[A11y.addSheetClipboard].frame.height, 44)
        try auditSheet(app, toolbarButton: app.buttons["Close"])
        let manual = app.buttons[A11y.addSheetManual]
        if !manual.isHittable { app.buttons[A11y.addSheetScanQR].swipeUp() }
        tap(manual)
        require(app.textFields[A11y.addName])
        XCTAssertFalse(app.buttons[A11y.addSubmit].isEnabled)
        XCTAssertGreaterThanOrEqual(app.buttons[A11y.addPaste].frame.height, 44)
        for type in ["TOTP", "HOTP", "Steam Guard"] {
            XCTAssertGreaterThanOrEqual(app.buttons[type].frame.height, 44)
        }
        scrollAndTap(app.buttons[A11y.addPaste], in: app)
        typeSecure("alice", into: app.textFields[A11y.addName])
        XCTAssertTrue(app.buttons[A11y.addSubmit].isEnabled)
        dismissKeyboardForAudit(app)
        require(app.buttons[A11y.addSubmit])
        let save = app.buttons[A11y.addSave]
        require(save)
        capture("Manual-Save-Button")
        XCTAssertGreaterThanOrEqual(save.frame.height, 44)
        XCTAssertLessThanOrEqual(save.frame.maxY, app.frame.maxY - 8)
        XCTAssertTrue(save.isHittable)
        try auditSheet(app, toolbarButton: app.buttons[A11y.addSubmit], inputs: [A11y.addSecret: sample.secret])
    }

    func testAccessibilityAuditOfAccountAndEditor() throws {
        var account = sample
        account.tags = ["Work", "Home"]
        let app = openVault([account])
        details(account, in: app)
        XCTAssertGreaterThanOrEqual(app.buttons[A11y.detailShortcutsID].frame.height, 44)
        XCTAssertGreaterThanOrEqual(app.buttons[A11y.detailRevealSecret].frame.height, 44)
        try audit(app)
        tap(app.buttons[A11y.detailEdit])
        require(app.textFields[A11y.editName])
        XCTAssertGreaterThanOrEqual(app.buttons[A11y.editPickIcon].frame.height, 44)
        let work = app.buttons["Remove Work"]
        let home = app.buttons["Remove Home"]
        require(work)
        require(home)
        capture("Editor-Tags")
        for button in [work, home] {
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
        }
        XCTAssertLessThanOrEqual(work.frame.maxX, home.frame.minX)
        let delete = app.buttons[A11y.editDelete]
        require(delete)
        XCTAssertLessThanOrEqual(delete.frame.maxY, app.frame.maxY - 8)
        try audit(app)
        scrollAndTap(work, in: app)
        XCTAssertTrue(work.waitForNonExistence(timeout: 3))
        require(home)
    }

    func testAccessibilityAuditOfBackupImportAndChangePassword() throws {
        let app = openVault([sample])
        settings(app)
        for (row, fields, submit) in [
            (A11y.prefsExport, [A11y.exportPassword], A11y.exportSubmit),
            (A11y.prefsImport, [A11y.importPassword], A11y.importSubmit),
            (A11y.prefsChange, [A11y.changeCurrent, A11y.changeNew, A11y.changeConfirm], A11y.changeSubmit)
        ] {
            scrollAndTap(app.buttons[row], in: app)
            require(app.buttons[submit])
            for name in fields {
                let field = app.secureTextFields[name]
                require(field)
                XCTAssertFalse(field.label.isEmpty)
                XCTAssertGreaterThanOrEqual(field.frame.height, 43.99)
            }
            try audit(app)
            goBack(app)
            require(app.buttons[A11y.prefsTimeout])
        }
    }

    func testAccessibilityAuditOfCameraFallbackAndConfirmation() throws {
        let uri = "otpauth://hotp/Acme:alice?secret=JBSWY3DPEHPK3PXP&issuer=Acme&counter=1"
        let app = openVault(clipboard: uri, camera: "denied")
        selectAddMethod(A11y.addSheetScanQR, in: app)
        require(app.staticTexts["Camera access is turned off"])
        let link = app.descendants(matching: .any)["Open Settings"].firstMatch
        require(link)
        XCTAssertGreaterThanOrEqual(link.frame.height, 43.99)
        capture("Scanner-CameraDenied")
        try audit(app)
        tap(app.buttons[A11y.scannerClose])
        tap(app.buttons[A11y.addSheetClipboard])
        requireExpandedForm("Confirm Account", in: app)
        require(app.textFields[A11y.addName])
        XCTAssertEqual(app.textFields[A11y.addName].value as? String, "alice")
        let add = app.buttons[A11y.addSave]
        require(add)
        capture("Confirm-Add-Button")
        XCTAssertGreaterThanOrEqual(add.frame.height, 44)
        XCTAssertLessThanOrEqual(add.frame.maxY, app.frame.maxY - 8)
        XCTAssertTrue(add.isHittable)
        try audit(app)
    }

    func testAccessibilityAuditOfUnlockVerificationAndTransfer() throws {
        let app = launchApp(seedPassword: password, accounts: [sample])
        require(app.secureTextFields[A11y.loginPassword], timeout: 12)
        try audit(app)
        enterPassword(password, in: app)
        details(sample, in: app)
        scrollAndTap(app.buttons[A11y.detailRevealSecret], in: app)
        require(app.secureTextFields[A11y.authPassword])
        try auditSheet(app, toolbarButton: app.buttons[A11y.authClose])
        typeSecure(password, into: app.secureTextFields[A11y.authPassword])
        scrollAndTap(app.buttons[A11y.authUnlock], in: app)
        let qr = app.images[A11y.transferQR]
        require(qr, timeout: 12)
        XCTAssertEqual(qr.label, "Account transfer QR code")
        try auditSheet(app, toolbarButton: app.buttons[A11y.transferClose])
        tap(app.buttons[A11y.transferClose])
        require(app.buttons[A11y.detailRevealSecret])
        XCTAssertFalse(app.staticTexts[sample.secret].exists)
    }

    func testAccessibilityAuditOfCloudRecoveryOptions() throws {
        let app = openVault([sample], cloud: .damagedLocal)
        tap(app.buttons[A11y.cloudReview])
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", A11y.conflictDetailsPrefix)).firstMatch
        tap(row)
        require(app.buttons["Restore from iCloud"])
        for action in ["Check again", A11y.conflictShortcutsID, "Restore from iCloud", "Postpone on this device"] {
            XCTAssertGreaterThanOrEqual(app.buttons[action].frame.height, 43.99, action)
        }
        capture("Cloud-Recovery")
        try audit(app)
        scrollAndTap(app.buttons["Postpone on this device"], in: app)
        require(app.buttons["Review now"])
        XCTAssertGreaterThanOrEqual(app.buttons["Review now"].frame.height, 43.99)
        try audit(app)
    }

    func testLargeTextCloudRecoveryKeepsActionsSeparate() {
        let app = launchApp(seedPassword: password, accounts: [sample], biometrics: .success,
                            cloud: .damagedLocal, textSize: .accessibilityExtraExtraLarge)
        let review = app.buttons[A11y.cloudReview]
        require(review, timeout: 12)
        scrollAndTap(review, in: app)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", A11y.conflictDetailsPrefix)).firstMatch
        let retry = app.buttons["Check again"]
        require(row)
        require(retry)
        XCTAssertLessThanOrEqual(row.frame.maxY, retry.frame.minY)
        capture("Cloud-Recovery-AX")
        tap(row)
        let repair = app.buttons["Restore from iCloud"]
        let later = app.buttons["Postpone on this device"]
        scrollTo(repair, in: app)
        require(repair)
        require(later)
        for action in [repair, later] {
            XCTAssertGreaterThanOrEqual(action.frame.minX, app.frame.minX)
            XCTAssertLessThanOrEqual(action.frame.maxX, app.frame.maxX)
        }
        XCTAssertLessThanOrEqual(repair.frame.maxY, later.frame.minY)
        capture("Cloud-Recovery-Actions-AX")
        tap(repair)
        require(app.alerts["Restore from iCloud?"])
        dismissAlert(button: "Cancel", in: app)
        scrollAndTap(later, in: app)
        require(app.buttons["Review now"])
        tap(app.buttons["Decide later"])
        require(id(A11y.listUndecryptable, in: app))
        XCTAssertFalse(review.exists)
    }

    func testAccessibilityAuditOfCoreControls() async throws {
        try await auditCoreControls(dark: false)
    }

    func testAccessibilityAuditInDarkMode() async throws {
        try await auditCoreControls(dark: true)
    }

    private func auditCoreControls(dark: Bool) async throws {
        var short = sample
        short.period = 5
        let app = launchApp(seedPassword: password, accounts: [short], biometrics: .success, dark: dark)
        require(app.buttons[A11y.listAdd].firstMatch, timeout: 12)
        let search = id(A11y.dockSearch, in: app)
        XCTAssertGreaterThanOrEqual(search.frame.height, 43.9)
        XCTAssertTrue(search.isHittable)
        // During numericText transitions the system can sample a fading digit
        // with no corresponding accessibility node. Start one second into
        // the cycle, with the expiring color and next code fully visible.
        let timer = id(A11y.liveCyclePill, in: app)
        let settled = try await waitUntil(timeout: .seconds(10)) {
            timer.value as? String == "4 s"
        }
        XCTAssertTrue(settled)
        try audit(app, expiringRow: true, dynamicType: true)
        settings(app)
        try audit(app, dynamicType: true)
        tap(app.buttons[A11y.prefsTimeout])
        require(app.buttons[A11y.timeout(15)])
        try audit(app, dynamicType: true)
    }
}
#endif
