import Foundation
import UIKit

/// Local-only, TTL-bounded pasteboard helper for OTP codes and secret keys.
enum SensitivePasteboard {
    static func expiration(for type: OTP_Type, step: Int, period: Int, at date: Date) -> Date? {
        if type == .HOTP { return date.addingTimeInterval(30) }
        let start = Double(step) * Double(period)
        let end = start + Double(period)
        guard period > 0, date.timeIntervalSince1970 >= start, date.timeIntervalSince1970 < end else { return nil }
        return Date(timeIntervalSince1970: end)
    }

    @discardableResult
    static func copy(_ code: AccountCurrentCode, at date: Date) -> Bool {
        copyReturningExpiry(code, at: date) != nil
    }

    static func copyReturningExpiry(_ code: AccountCurrentCode, at date: Date) -> Date? {
        guard let value = code.currentCode,
              let expiry = expiration(for: code.type, step: code.counter, period: code.period, at: date) else { return nil }
        copy(value, expires: expiry)
        return expiry
    }

    static func copy(_ value: String, lifetime: TimeInterval = 60) {
        copy(value, expires: Date().addingTimeInterval(lifetime))
    }

    static func copy(_ value: String, expires: Date) {
        guard expires > Date() else { return }
        UIPasteboard.codeDestination.setItems(
            [[UIPasteboard.typeAutomatic: value]],
            options: [
                .expirationDate: expires,
                .localOnly: true
            ]
        )
    }
}

extension UIPasteboard {
    fileprivate static var codeDestination: UIPasteboard {
        #if DEBUG && targetEnvironment(macCatalyst)
        // Native tests share a desktop with the developer.
        if UITestLaunch.isActive { return testImport }
        #endif
        return .general
    }

    /// Never inspect the host clipboard when opening an add sheet in a UI test.
    static var accountImport: UIPasteboard {
        #if DEBUG
        if UITestLaunch.isActive { return testImport }
        #endif
        return .general
    }

    #if DEBUG
    private static let testImport: UIPasteboard = {
        let pasteboard = UIPasteboard.withUniqueName()
        let environment = ProcessInfo.processInfo.environment
        if let payload = environment["UITEST_CLIPBOARD_QR"] {
            pasteboard.image = QRImageEncoder.image(for: payload)
        } else {
            pasteboard.string = environment["UITEST_CLIPBOARD"]
        }
        return pasteboard
    }()
    #endif
}
