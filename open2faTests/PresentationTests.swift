import UIKit
import XCTest
@testable import open2fa
#if !targetEnvironment(macCatalyst)
import AVFoundation
#endif

@MainActor
final class PresentationTests: XCTestCase {
    #if !targetEnvironment(macCatalyst)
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
            let foreground = try XCTUnwrap(UIColor(named: "CalmExpiring"))
            let surface = try XCTUnwrap(UIColor(named: "CalmExpiringSurface"))
            let a = luminance(foreground.resolvedColor(with: traits))
            let b = luminance(surface.resolvedColor(with: traits))
            let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
            print("Expiring contrast \(style == .light ? "light" : "dark"): \(ratio)")
            XCTAssertGreaterThanOrEqual(ratio, 4.5)
        }
        let end = Date(timeIntervalSince1970: 60)
        XCTAssertTrue(CycleClockState.evaluate(at: end.addingTimeInterval(-5), period: 30).isExpiring)
        XCTAssertFalse(CycleClockState.evaluate(at: end, period: 30).isExpiring)
    }

    func testLocalizedCountsAndUniqueKeys() throws {
        let locale = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("open2fa/Locale")
        let keys = [
            "Successfully exported %d accounts", "Successfully imported %d accounts",
            "%d accounts will be saved to an encrypted file.", "Failed to import %d accounts",
            "Updated accounts: %d", "Skipped accounts: %d", "New accounts: %lld",
            "Unreadable accounts: %lld", "Skipped accounts: %lld", "Duplicates: %d",
            "Updates declined: %d", "%d accounts · AES-256",
            "%d records could not be opened. They may belong to another vault or a newer version of the app."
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
                let specifier = key.contains("%lld") ? "%lld" : "%d"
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
}
