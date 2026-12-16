import UIKit
import XCTest
@testable import open2fa
#if !targetEnvironment(macCatalyst)
import AVFoundation
#endif

@MainActor
final class PresentationTests: XCTestCase {
    #if !targetEnvironment(macCatalyst)
    func testScannerChangesTorchOnlyWhileInUseAndSwitchesItOffOnFailure() async {
        var changes = [Bool]()
        var allowSwitch = false
        let access = ScannerAccess(status: { .authorized }, torch: { enabled in
            guard allowSwitch else { throw CocoaError(.featureUnsupported) }
            changes.append(enabled)
        })
        XCTAssertTrue(access.hasTorch)
        access.setTorch(true)
        XCTAssertFalse(access.isTorchOn)
        await access.refresh()
        access.setTorch(true)
        XCTAssertFalse(access.isTorchOn)
        allowSwitch = true
        access.setTorch(true)
        access.setTorch(true)
        XCTAssertTrue(access.isTorchOn)
        access.failed()
        access.setTorch(false)
        XCTAssertFalse(access.isTorchOn)
        XCTAssertEqual(changes, [true, false])
    }

    func testScannerRefreshesAfterPermissionRequestAndSettings() async {
        final class Permission {
            var status = AVAuthorizationStatus.notDetermined
            var requests = 0
        }
        let allowed = Permission()
        let granted = ScannerAccess(status: { allowed.status }, request: {
            allowed.status = .authorized
            return true
        })
        await granted.refresh()
        XCTAssertEqual(granted.state, .ready)

        let permission = Permission()
        let access = ScannerAccess(status: { permission.status }, request: {
            permission.requests += 1
            permission.status = .denied
            return false
        })
        await access.refresh()
        XCTAssertEqual(access.state, .denied)
        await access.refresh()
        XCTAssertEqual(access.state, .denied)
        XCTAssertEqual(permission.requests, 1)
        permission.status = .authorized
        await access.refresh()
        XCTAssertEqual(access.state, .ready)
        access.failed()
        XCTAssertEqual(access.state, .unavailable)
        await access.refresh()
        XCTAssertEqual(access.state, .ready)
        permission.status = .restricted
        await access.refresh()
        XCTAssertEqual(access.state, .restricted)
        XCTAssertEqual(permission.requests, 1)
    }
    #endif

    func testExpiringTextMeetsContrastTargetInBothAppearances() throws {
        try assertTextContrast("CalmExpiring", on: ["CalmExpiringSurface", "CalmSurface", "CalmCanvas"])
        let end = Date(timeIntervalSince1970: 60)
        XCTAssertTrue(CycleClockState.evaluate(at: end.addingTimeInterval(-5), period: 30).isExpiring)
        XCTAssertFalse(CycleClockState.evaluate(at: end, period: 30).isExpiring)
    }

    func testLabelsButtonsAndCopyFeedbackMeetContrastTargetInBothAppearances() throws {
        let surfaces = ["CalmCanvas", "CalmSurface", "CalmSurfaceSubtle", "CalmSidebar", "CalmChipInactive"]
        try assertTextContrast("CalmInk", on: surfaces)
        try assertTextContrast("CalmSecondary", on: surfaces)
        try assertTextContrast("CalmInkOnPrimary", on: ["CalmInk", "CalmSecondary"])
        try assertTextContrast("CalmCopied", on: ["CalmCopiedSurface", "CalmSurface", "CalmCanvas"])
    }

    private func assertTextContrast(_ text: String, on backgrounds: [String],
                                    file: StaticString = #filePath, line: UInt = #line) throws {
        func luminance(_ color: UIColor) -> Double {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a))
            XCTAssertEqual(a, 1)
            func linear(_ component: CGFloat) -> Double {
                let v = Double(component)
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let foreground = try XCTUnwrap(UIColor(named: text))
            let a = luminance(foreground.resolvedColor(with: traits))
            for background in backgrounds {
                let surface = try XCTUnwrap(UIColor(named: background))
                let b = luminance(surface.resolvedColor(with: traits))
                let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
                XCTAssertGreaterThanOrEqual(ratio, 4.5,
                    "\(text) on \(background) in \(style == .light ? "light" : "dark") mode",
                    file: file, line: line)
            }
        }
    }

    func testLocalizedCountsAndUniqueKeys() throws {
        let locale = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("open2fa/Locale")
        let keys = [
            "backup.exportedCount", "backup.importedCount", "backup.accountCount", "qr.failedToImport",
            "backup.updatedCount", "backup.skippedCount", "backup.newCount", "backup.unreadableCount",
            "backup.skippedPreview", "backup.duplicates", "backup.declined", "unlock.accountCount",
            "vault.unreadableRecords"
        ]
        var reference: Set<String>?
        for language in ["en", "ru"] {
            let url = locale.appendingPathComponent("\(language).lproj/Localizable.strings")
            let data = try Data(contentsOf: url)
            let source = String(decoding: data, as: UTF8.self)
            let pairs = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
            let lines = source.split(separator: "\n").filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("\"") }
            XCTAssertEqual(lines.count, pairs.count, "Duplicate keys in \(language)")
            if let reference { XCTAssertEqual(reference, Set(pairs.keys)) }
            reference = Set(pairs.keys)
            for key in keys {
                let format = try XCTUnwrap(pairs[key])
                let specifier = format.contains("%lld") ? "%lld" : "%d"
                XCTAssertTrue(format.contains(specifier))
                for count in [0, 1, 2, 5, 11, 21, 22] {
                    let rendered = String(format: format, count)
                    XCTAssertEqual(rendered, format.replacingOccurrences(of: specifier, with: String(count)))
                    XCTAssertFalse(rendered.contains("\(count) accounts"))
                    XCTAssertFalse(rendered.contains("\(count) аккаунтов"))
                    XCTAssertFalse(rendered.contains("\(count) records"))
                }
            }
        }
    }

    func testGeneratedStringsInAppAndPackage() {
        let russian = Bundle.main.preferredLocalizations.first == "ru"
        XCTAssertEqual(L10n.Common.cancel, russian ? "Отмена" : "Cancel")
        XCTAssertEqual(L10n.Backup.row(42, "50%"), russian ? "Строка 42 — 50%" : "Row 42 — 50%")
        XCTAssertEqual(L10n.Account.totpSummary("SHA1", 6, 30),
                       russian ? "TOTP · SHA1 · 6 цифр · 30 с" : "TOTP · SHA1 · 6 digits · 30 s")
        XCTAssertTrue(L10n.Codes.hotpCounter(.max).hasSuffix(String(UInt.max)))
        XCTAssertEqual(OTPAuthURL.ParseError.invalidParameter("period").errorDescription,
                       russian ? "Неверный параметр: period" : "Invalid parameter: period")
        XCTAssertEqual(String(localized: CopyCodeIntent.title), russian ? "Копировать код" : "Copy code")
    }
}
