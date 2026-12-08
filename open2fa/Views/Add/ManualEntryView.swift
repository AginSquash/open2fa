import SwiftUI
import UIKit

/// Manual account entry screen (`Col 14 · Manual Entry`) with `TOTP / HOTP / Steam Guard` switch and live code preview.
struct ManualEntryView: View {
    enum EntryKind: String, CaseIterable, Identifiable {
        case totp = "TOTP"
        case hotp = "HOTP"
        case steam = "Steam Guard"

        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var onSaved: () -> Void = {}

    @State private var entryKind: EntryKind = .totp
    @State private var issuer = ""
    @State private var name = ""
    @State private var secret = ""
    @State private var tagsText = ""
    @State private var digits = 6
    @State private var period = 30
    @State private var algorithm: OTPHashAlgorithm = .sha1
    @State private var counterText = ""
    @State private var showAdvanced = false
    @State private var errorMessage: String?

    @FocusState private var field: Field?
    private enum Field { case issuer, name, secret, counter, tags }

    private var otpType: OTP_Type {
        entryKind == .hotp ? .HOTP : .TOTP
    }

    private var isSteam: Bool {
        entryKind == .steam
    }

    private var parsedTags: [String] {
        tagsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var previewAccount: AccountData? {
        let cleanedSecret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedSecret.isEmpty, let decoded = cleanedSecret.base32DecodedData, !decoded.isEmpty else {
            return nil
        }
        let counter = entryKind == .hotp ? (UInt(counterText) ?? 0) : 0
        let account = AccountData(
            type: otpType,
            name: name.isEmpty ? "Preview" : name,
            issuer: issuer,
            secret: decoded,
            counter: counter,
            digits: isSteam ? 5 : digits,
            period: isSteam ? 30 : period,
            algorithm: algorithm,
            steam: isSteam
        )
        return (try? account.validateOTP()) != nil ? account : nil
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            ScrollView {
                VStack(spacing: CalmLayout.sectionSpacing) {
                    typeSelector
                    fieldsCard
                    if entryKind == .hotp {
                        hotpCounterCard
                    }
                    optionsCard
                    if let previewAccount {
                        livePreviewBar(for: previewAccount)
                    }
                    saveButton
                }
                .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
        }
        .navigationTitle("Manual entry")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add", action: save)
                    .font(.body.weight(.semibold))
                    .disabled(!canSave)
            }
        }
        .tint(CalmColor.ink)
        .autofocus($field, .name)
        .alert("Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var typeSelector: some View {
        HStack(spacing: 4) {
            ForEach(EntryKind.allCases) { kind in
                let isSelected = entryKind == kind
                Button {
                    entryKind = kind
                } label: {
                    Text(kind.rawValue)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(isSelected ? CalmColor.inkOnPrimary : CalmColor.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(isSelected ? CalmColor.ink : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(CalmColor.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(CalmColor.surfaceBorder, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.addType)
    }

    private var fieldsCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)) {
            fieldRow(label: "Service") {
                TextField("Issuer", text: $issuer)
                    .font(.body)
                    .foregroundStyle(CalmColor.ink)
                    .focused($field, equals: .issuer)
                    .submitLabel(.next)
                    .onSubmit { field = .name }
                    .accessibilityIdentifier(AccessibilityID.addIssuer)
            }

            CalmDivider(leadingInset: 16, trailingInset: 16)

            fieldRow(label: "Account") {
                TextField("Name", text: $name)
                    .font(.body)
                    .foregroundStyle(CalmColor.ink)
                    .focused($field, equals: .name)
                    .submitLabel(.next)
                    .onSubmit { field = .secret }
                    .accessibilityIdentifier(AccessibilityID.addName)
            }

            CalmDivider(leadingInset: 16, trailingInset: 16)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Secret key (Base32)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(CalmColor.secondary)
                    Spacer()
                    Button("Paste") {
                        pasteSecret()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CalmColor.ink)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(CalmColor.surfaceSubtle, in: Capsule())
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AccessibilityID.addPaste)
                }

                TextField("JBSW Y3DP EHPK 3PXP", text: $secret)
                    .font(CalmTypography.monospaceSecret)
                    .foregroundStyle(CalmColor.ink)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
                    .focused($field, equals: .secret)
                    .submitLabel(.done)
                    .onSubmit(save)
                    .accessibilityIdentifier(AccessibilityID.addSecret)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private var hotpCounterCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)) {
            fieldRow(label: "Counter") {
                TextField("0", text: $counterText)
                    .font(.body.monospacedDigit())
                    .foregroundStyle(CalmColor.ink)
                    .keyboardType(.numberPad)
                    .focused($field, equals: .counter)
                    .accessibilityIdentifier(AccessibilityID.addCounter)
            }
        }
    }

    private var optionsCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tags")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(CalmColor.secondary)
                    TextField("Work, Personal", text: $tagsText)
                        .font(.body)
                        .foregroundStyle(CalmColor.ink)
                        .autocorrectionDisabled()
                        .focused($field, equals: .tags)
                        .accessibilityIdentifier(AccessibilityID.addTags)
                }

                if !isSteam {
                    CalmDivider(leadingInset: 0, trailingInset: 0)

                    DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                        VStack(spacing: 12) {
                            HStack {
                                Text("Digits")
                                    .foregroundStyle(CalmColor.ink)
                                Spacer()
                                Picker("Digits", selection: $digits) {
                                    Text("6").tag(6)
                                    Text("7").tag(7)
                                    Text("8").tag(8)
                                }
                                .pickerStyle(.segmented)
                                .frame(maxWidth: 180)
                                .accessibilityIdentifier(AccessibilityID.addDigits)
                            }
                            .padding(.top, 8)

                            if entryKind == .totp {
                                Stepper(value: $period, in: 1...300) {
                                    Text("Period: \(period) s")
                                        .foregroundStyle(CalmColor.ink)
                                }
                                .accessibilityIdentifier(AccessibilityID.addPeriod)
                            }

                            HStack {
                                Text("Algorithm")
                                    .foregroundStyle(CalmColor.ink)
                                Spacer()
                                Picker("Algorithm", selection: $algorithm) {
                                    Text("SHA1").tag(OTPHashAlgorithm.sha1)
                                    Text("SHA256").tag(OTPHashAlgorithm.sha256)
                                    Text("SHA512").tag(OTPHashAlgorithm.sha512)
                                }
                                .pickerStyle(.menu)
                                .accessibilityIdentifier(AccessibilityID.addAlgorithm)
                            }
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CalmColor.ink)
                    .tint(CalmColor.secondary)
                }
            }
        }
    }

    private func livePreviewBar(for account: AccountData) -> some View {
        CalmCard(contentPadding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
            HStack(spacing: 12) {
                if account.type == .TOTP || account.steam {
                    LiveCyclePill(period: account.effectivePeriod, size: .detail)
                } else {
                    Text("HOTP")
                        .font(CalmTypography.cyclePill)
                        .foregroundStyle(CalmColor.secondary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(CalmColor.surfaceSubtle, in: Capsule())
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Live preview")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(CalmColor.secondary)
                    TimelineView(.periodic(from: .now, by: 1.0)) { context in
                        let raw = account.code(at: context.date)
                        Text(CodeFormatter.display(raw, isSteam: account.steam))
                            .font(CalmTypography.rowCode)
                            .foregroundStyle(CalmColor.ink)
                            .contentTransition(.numericText())
                    }
                }

                Spacer()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.addLivePreview)
    }

    private var saveButton: some View {
        Button("Save", action: save)
            .buttonStyle(.calmPrimary)
            .accessibilityIdentifier(AccessibilityID.addSave)
            .keyboardShortcut(.defaultAction)
    }

    private func fieldRow<Content: View>(label: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(CalmColor.secondary)
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func pasteSecret() {
        guard let raw = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            errorMessage = String(localized: "Nothing to paste")
            return
        }
        if raw.lowercased().hasPrefix("otpauth://"), let parsed = try? OTPAuthURL(string: raw) {
            issuer = parsed.issuer
            name = parsed.name
            secret = parsed.secret
            digits = parsed.digits
            period = parsed.period
            algorithm = parsed.algorithm
            if parsed.steam {
                entryKind = .steam
            } else if parsed.type == .HOTP {
                entryKind = .hotp
                counterText = String(parsed.counter)
            } else {
                entryKind = .totp
            }
        } else {
            secret = raw
        }
    }

    private func save() {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errorMessage = String(localized: "Name cannot be empty")
            return
        }
        do {
            guard let editor = app.editor else { throw AccountEditorError.locked }
            let counterValue: UInt
            if entryKind == .hotp {
                let rawCounter = counterText.trimmingCharacters(in: .whitespacesAndNewlines)
                if rawCounter.isEmpty {
                    counterValue = 0
                } else if let parsedCounter = UInt(rawCounter) {
                    counterValue = parsedCounter
                } else {
                    throw OTPAuthURL.ParseError.invalidParameter("counter")
                }
            } else {
                counterValue = 0
            }

            try editor.add(
                name: name,
                issuer: issuer.trimmingCharacters(in: .whitespacesAndNewlines),
                secret: secret,
                digits: isSteam ? 6 : digits,
                period: isSteam ? 30 : period,
                algorithm: algorithm,
                type: otpType,
                counter: counterValue,
                steam: isSteam,
                tags: parsedTags
            )
            onSaved()
            dismiss()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
