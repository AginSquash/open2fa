//
//  CodePreview.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 05.06.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI
import UIKit

struct CodePreview: View {
    @AppStorage(AppSettings.SettingsKeys.hideCodesUntilTap.rawValue) private var hideCodes = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false
    @State private var isCopied = false
    @State private var copyTick = 0

    let code: AccountCurrentCode

    /// "123 456" (or "1234 5678" for 8 digits).
    var codeSpaced: String {
        guard let digits = code.currentCode, !digits.isEmpty else {
            return String(localized: "Code unavailable")
        }
        if hideCodes && !revealed {
            return String(repeating: "•", count: digits.count)
        }
        let mid = digits.index(digits.startIndex, offsetBy: digits.count / 2)
        return digits[..<mid] + " " + digits[mid...]
    }

    private var canCopy: Bool { code.currentCode != nil }

    func getParsedName(name: String, issuer: String) -> String {
        issuer.isEmpty ? name : "\(issuer) (\(name))"
    }

    var body: some View {
        ZStack {
            VStack(alignment: .leading) {
                Text(getParsedName(name: code.name, issuer: code.issuer))
                    .lineLimit(1)
                Text(codeSpaced)
                    .font(canCopy ? .system(size: 21).monospacedDigit() : .system(size: 15))
                    .foregroundColor(canCopy ? .primary : .secondary)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .snappy, value: code.currentCode)
                if let next = code.upcomingCode, !hideCodes || revealed {
                    Text(next)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("code.next")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(isCopied ? 0 : 1)

            Text("Copied!")
                .font(.system(size: 21))
                .opacity(isCopied ? 1 : 0)
        }
        .animation(.easeInOut(duration: 0.15), value: isCopied)
        .contentShape(Rectangle())
        .frame(minHeight: 40)
        .onChange(of: hideCodes) { revealed = false }
        .onDisappear { revealed = false }
        .onTapGesture { if canCopy { copy() } }
        .sensoryFeedback(.success, trigger: copyTick)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("code.\(code.issuer).\(code.name)")
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(spelledCode)
        .accessibilityAddTraits(canCopy ? .isButton : [])
        .accessibilityHint(canCopy ? String(localized: "Copies the code") : "")
    }

    private var accessibilityName: String {
        code.issuer.isEmpty ? code.name : "\(code.issuer), \(code.name)"
    }

    private var spelledCode: String {
        guard let digits = code.currentCode, canCopy, !hideCodes || revealed else { return String(localized: "Hidden") }
        return digits.map { String($0) }.joined(separator: " ")
    }

    func copy() {
        if hideCodes && !revealed {
            revealed = true
            return
        }
        guard SensitivePasteboard.copy(code, at: Date()) else { return }
        copyTick += 1
        isCopied = true
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            isCopied = false
        }
    }
}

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
        UIPasteboard.general.setItems(
            [[UIPasteboard.typeAutomatic: value]],
            options: [
                .expirationDate: expires,
                .localOnly: true
            ]
        )
    }
}

struct CodePreview_Previews: PreviewProvider {
    static var previews: some View {
        CodePreview(code: AccountCurrentCode(id: NSUUID().uuidString, type: .TOTP, name: "Preview test", issuer: "Issuer", currentCode: "123456", creation_date: Date()))
            .previewLayout(.fixed(width: 300, height: 80))
    }
}
