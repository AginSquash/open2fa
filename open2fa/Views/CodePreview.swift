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
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(isCopied ? 0 : 1)

            Text("Copied!")
                .font(.system(size: 21))
                .opacity(isCopied ? 1 : 0)
        }
        .animation(.easeInOut(duration: 0.15), value: isCopied)
        .contentShape(Rectangle())
        .frame(height: 40)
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
        guard let value = code.currentCode else { return }
        // The code is useless after this step ends; do not leave it on the pasteboard longer.
        SensitivePasteboard.copy(value, lifetime: code.remaining(at: Date()) + 1)
        copyTick += 1
        isCopied = true
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            isCopied = false
        }
    }
}

enum SensitivePasteboard {
    static func copy(_ value: String, lifetime: TimeInterval = 60) {
        UIPasteboard.general.setItems(
            [[UIPasteboard.typeAutomatic: value]],
            options: [
                .expirationDate: Date().addingTimeInterval(lifetime),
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
