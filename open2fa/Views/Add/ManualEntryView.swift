import SwiftUI
import UIKit

/// Manual account entry screen (`Col 14 · Manual Entry`) with `TOTP / HOTP / Steam Guard` switch and live code preview.
struct ManualEntryView: View {
    enum EntryKind: CaseIterable, Identifiable {
        case totp, hotp, steam

        var id: Self { self }

        var title: String {
            switch self {
            case .totp: "TOTP"
            case .hotp: "HOTP"
            case .steam: L10n.Account.steamGuard
            }
        }
    }

    @Environment(\.calmReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var onSaved: (() -> Void)?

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
        CodesListModel.uniqueTags(tagsText.components(separatedBy: ","))
    }

    private var counterValue: UInt? {
        let trimmed = counterText.trimmingCharacters(in: .whitespacesAndNewlines)
        return entryKind != .hotp || trimmed.isEmpty ? 0 : UInt(trimmed)
    }

    private var previewAccount: AccountData? {
        let cleanedSecret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedSecret.isEmpty, let decoded = cleanedSecret.base32DecodedData, !decoded.isEmpty else {
            return nil
        }
        guard let counter = counterValue else { return nil }
        let account = AccountData(
            type: otpType,
            name: name.isEmpty ? L10n.Add.preview : name,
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
        CalmAccountForm { narrow in
            typeSelector
            fieldsCard(narrow: narrow)
            if entryKind == .hotp {
                hotpCounterCard
            }
            optionsCard
            if let previewAccount {
                livePreviewBar(for: previewAccount, narrow: narrow)
            }
            saveButton
        }
        .navigationTitle(L10n.Add.manualEntry)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L10n.Common.add, action: save)
                    .font(.body.weight(.semibold))
                    .disabled(!canSave)
                    .accessibilityIdentifier(AccessibilityID.addSubmit)
            }
        }
        .tint(CalmColor.ink)
        .autofocus($field, .name)
        .alert(L10n.Common.error, isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button(L10n.Common.ok, role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var typeSelector: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        let container = RoundedRectangle(cornerRadius: typeSize.isAccessibilitySize ? 22 : 26, style: .continuous)
        return layout {
            ForEach(EntryKind.allCases) { kind in
                let isSelected = entryKind == kind
                Button {
                    entryKind = kind
                } label: {
                    Text(kind.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(isSelected ? CalmColor.inkOnPrimary : CalmColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .frame(minHeight: CalmLayout.minTapTarget)
                        .background(isSelected ? CalmColor.ink : Color.clear, in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(CalmColor.surface, in: container)
        .overlay(container.strokeBorder(CalmColor.surfaceBorder, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.addType)
    }

    private func fieldsCard(narrow: Bool) -> some View {
        let inset: CGFloat = narrow ? 4 : 6
        return CalmCard(contentPadding: EdgeInsets(top: inset, leading: 0, bottom: inset, trailing: 0)) {
            CalmFieldRow(title: L10n.Account.service, focus: $field, value: .issuer) {
                TextField(L10n.Account.issuer, text: $issuer)
                    .font(.body)
                    .foregroundStyle(CalmColor.ink)
                    .submitLabel(.next)
                    .onSubmit { field = .name }
                    .accessibilityIdentifier(AccessibilityID.addIssuer)
            }

            CalmDivider(leadingInset: 16, trailingInset: 16)

            CalmFieldRow(title: L10n.Account.title, focus: $field, value: .name) {
                TextField(L10n.Account.name, text: $name)
                    .font(.body)
                    .foregroundStyle(CalmColor.ink)
                    .submitLabel(.next)
                    .onSubmit { field = .secret }
                    .accessibilityIdentifier(AccessibilityID.addName)
            }

            CalmDivider(leadingInset: 16, trailingInset: 16)

            VStack(alignment: .leading, spacing: 6) {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                    : AnyLayout(HStackLayout())
                layout {
                    Text(L10n.Add.base32Key)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(CalmColor.secondary)
                    if !typeSize.isAccessibilitySize { Spacer() }
                    Button(action: pasteSecret) {
                        Text(L10n.Add.paste)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CalmColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .frame(minHeight: 26)
                            .background(CalmColor.surfaceSubtle, in: Capsule())
                            .frame(minHeight: CalmLayout.minTapTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AccessibilityID.addPaste)
                }

                TextField("JBSW Y3DP EHPK 3PXP", text: $secret)
                    .font(CalmTypography.monospaceSecret)
                    .accessibilityLabel(L10n.Add.base32Key)
                    .foregroundStyle(CalmColor.ink)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
                    .focused($field, equals: .secret)
                    .frame(minHeight: CalmLayout.minTapTarget)
                    .contentShape(Rectangle())
                    .submitLabel(.done)
                    .onSubmit(save)
                    .accessibilityIdentifier(AccessibilityID.addSecret)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, narrow ? 6 : 10)
        }
    }

    private var hotpCounterCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)) {
            CalmFieldRow(title: L10n.Account.counter, focus: $field, value: .counter) {
                TextField("0", text: $counterText)
                    .font(.body.monospacedDigit())
                    .foregroundStyle(CalmColor.ink)
                    .keyboardType(.numberPad)
                    .accessibilityIdentifier(AccessibilityID.addCounter)
            }
        }
    }

    private var optionsCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.Account.tags)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(CalmColor.secondary)
                    TextField(L10n.Add.tagExamples, text: $tagsText)
                        .font(.body)
                        .foregroundStyle(CalmColor.ink)
                        .autocorrectionDisabled()
                        .focused($field, equals: .tags)
                        .accessibilityIdentifier(AccessibilityID.addTags)
                }

                if !isSteam {
                    CalmDivider(leadingInset: 0, trailingInset: 0)

                    DisclosureGroup(L10n.Account.advanced, isExpanded: $showAdvanced) {
                        VStack(spacing: 12) {
                            HStack {
                                Text(L10n.Account.digits)
                                    .foregroundStyle(CalmColor.ink)
                                Spacer()
                                Picker(L10n.Account.digits, selection: $digits) {
                                    Text(verbatim: "6").tag(6)
                                    Text(verbatim: "7").tag(7)
                                    Text(verbatim: "8").tag(8)
                                }
                                .pickerStyle(.segmented)
                                .frame(maxWidth: 180)
                                .accessibilityIdentifier(AccessibilityID.addDigits)
                            }
                            .padding(.top, 8)

                            if entryKind == .totp {
                                Stepper(value: $period, in: 1...300) {
                                    Text(L10n.Account.period(period))
                                        .foregroundStyle(CalmColor.ink)
                                }
                                .accessibilityIdentifier(AccessibilityID.addPeriod)
                            }

                            HStack {
                                Text(L10n.Account.algorithm)
                                    .foregroundStyle(CalmColor.ink)
                                Spacer()
                                Picker(L10n.Account.algorithm, selection: $algorithm) {
                                    Text(verbatim: "SHA1").tag(OTPHashAlgorithm.sha1)
                                    Text(verbatim: "SHA256").tag(OTPHashAlgorithm.sha256)
                                    Text(verbatim: "SHA512").tag(OTPHashAlgorithm.sha512)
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

    private func livePreviewBar(for account: AccountData, narrow: Bool) -> some View {
        let inset: CGFloat = narrow ? 8 : 12
        return CalmCard(contentPadding: EdgeInsets(top: inset, leading: 16, bottom: inset, trailing: 16)) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                if account.type == .TOTP || account.steam {
                    LiveCyclePill(period: account.effectivePeriod, size: .detail)
                } else {
                    Text(verbatim: "HOTP")
                        .font(CalmTypography.cyclePill)
                        .foregroundStyle(CalmColor.secondary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 28)
                        .background(CalmColor.surfaceSubtle, in: Capsule())
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.Add.livePreview)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(CalmColor.secondary)
                    TimelineView(CycleClockState.schedule()) { context in
                        let raw = account.code(at: context.date)
                        Text(CodeFormatter.display(raw, isSteam: account.steam))
                            .font(CalmTypography.rowCode)
                            .foregroundStyle(CalmColor.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .contentTransition(reduceMotion ? .identity : .numericText())
                    }
                }

                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.addLivePreview)
    }

    private var saveButton: some View {
        Button(L10n.Common.save, action: save)
            .buttonStyle(.calmPrimary)
            .disabled(!canSave)
            .accessibilityIdentifier(AccessibilityID.addSave)
            .keyboardShortcut(.defaultAction)
    }

    private func pasteSecret() {
        guard let raw = UIPasteboard.accountImport.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            errorMessage = L10n.Qr.nothingToPaste
            return
        }
        if raw.lowercased().hasPrefix("otpauth://"), let parsed = try? OTPAuthURL(string: raw) {
            issuer = parsed.issuer
            name = parsed.name
            secret = parsed.secret
            // Steam always previews five characters. The numeric picker that
            // reappears when the user selects TOTP or HOTP starts at six.
            digits = parsed.steam && parsed.digits == 5 ? 6 : parsed.digits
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
            errorMessage = L10n.Account.emptyName
            return
        }
        do {
            guard let editor = app.editor else { throw AccountEditorError.locked }
            guard let counterValue else { throw OTPAuthURL.ParseError.invalidParameter("counter") }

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
            if let onSaved { onSaved() } else { dismiss() }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
