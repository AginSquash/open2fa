import SwiftUI

/// Confirmation screen shown after scanning a QR code or pasting an `otpauth://` link (`Col 7 · Confirm Account`).
struct ConfirmAccountView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    let parsed: OTPAuthURL
    let onSaved: () -> Void

    @State private var issuer: String
    @State private var name: String
    @State private var tagsText: String = ""
    @State private var isFavorite: Bool = false
    @State private var errorMessage: String?

    init(parsed: OTPAuthURL, onSaved: @escaping () -> Void) {
        self.parsed = parsed
        self.onSaved = onSaved
        _issuer = State(wrappedValue: parsed.issuer)
        _name = State(wrappedValue: parsed.name)
    }

    private var parsedTags: [String] {
        tagsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var previewAccount: AccountData? {
        guard let decoded = parsed.secret.base32DecodedData else { return nil }
        return AccountData(
            type: parsed.type,
            name: name.isEmpty ? "Account" : name,
            issuer: issuer,
            secret: decoded,
            counter: parsed.counter,
            digits: parsed.digits,
            period: parsed.period,
            algorithm: parsed.algorithm,
            steam: parsed.steam
        )
    }

    private var effectivePeriod: Int {
        parsed.steam ? 30 : parsed.period
    }

    private var parametersSummary: String {
        if parsed.steam {
            return String(format: String(localized: "Steam Guard · %d s"), effectivePeriod)
        }
        let algo = parsed.algorithm.rawValue.uppercased()
        if parsed.type == .HOTP {
            return String(format: String(localized: "HOTP · %@ · %d digits"), algo, parsed.digits)
        }
        return String(format: String(localized: "TOTP · %@ · %d digits · %d s"), algo, parsed.digits, effectivePeriod)
    }

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            ScrollView {
                VStack(spacing: CalmLayout.sectionSpacing) {
                    livePreviewCard
                    detailsCard
                    saveButton
                }
                .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
        }
        .navigationTitle("Confirm Account")
        .navigationBarTitleDisplayMode(.inline)
        .tint(CalmColor.ink)
        .alert("Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var livePreviewCard: some View {
        CalmCard(
            cornerRadius: CalmLayout.heroCardCornerRadius,
            contentPadding: EdgeInsets(top: 18, leading: 20, bottom: 20, trailing: 20)
        ) {
            VStack(spacing: 12) {
                HStack {
                    if parsed.type == .TOTP || parsed.steam {
                        LiveCyclePill(period: effectivePeriod, size: .detail)
                    } else {
                        Text("HOTP · #\(parsed.counter)")
                            .font(CalmTypography.cyclePill)
                            .foregroundStyle(CalmColor.secondary)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(CalmColor.surfaceSubtle, in: Capsule())
                    }

                    Spacer()

                    Button {
                        isFavorite.toggle()
                    } label: {
                        Image(systemName: isFavorite ? "star.fill" : "star")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(isFavorite ? CalmColor.accent : CalmColor.secondary)
                            .frame(width: 36, height: 36)
                            .background(CalmColor.surfaceSubtle, in: Circle())
                            .frame(width: CalmLayout.minTapTarget, height: CalmLayout.minTapTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isFavorite ? String(localized: "Unfavorite") : String(localized: "Favorite"))
                }

                ServiceBadgeView(issuer: issuer, name: name, style: .hero)

                VStack(spacing: 3) {
                    Text(issuer.isEmpty ? (name.isEmpty ? String(localized: "New account") : name) : issuer)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(CalmColor.ink)
                        .lineLimit(1)

                    if !issuer.isEmpty && !name.isEmpty {
                        Text(name)
                            .font(.subheadline)
                            .foregroundStyle(CalmColor.secondary)
                            .lineLimit(1)
                    }
                }

                TimelineView(.periodic(from: .now, by: 1.0)) { context in
                    let raw = previewAccount?.code(at: context.date)
                    let state = CycleClockState.evaluate(at: context.date, period: effectivePeriod)
                    let expiring = (parsed.type == .TOTP || parsed.steam) && state.isExpiring
                    Text(CodeFormatter.display(raw, isSteam: parsed.steam))
                        .font(CalmTypography.heroCode)
                        .foregroundStyle(expiring ? CalmColor.expiring : CalmColor.ink)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var detailsCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)) {
            fieldRow(label: "Service") {
                TextField("Issuer", text: $issuer)
                    .font(.body)
                    .foregroundStyle(CalmColor.ink)
                    .accessibilityIdentifier(AccessibilityID.addIssuer)
            }

            CalmDivider(leadingInset: 16, trailingInset: 16)

            fieldRow(label: "Account") {
                TextField("Name", text: $name)
                    .font(.body)
                    .foregroundStyle(CalmColor.ink)
                    .accessibilityIdentifier(AccessibilityID.addName)
            }

            CalmDivider(leadingInset: 16, trailingInset: 16)

            fieldRow(label: "Tags") {
                TextField("Work, Personal", text: $tagsText)
                    .font(.body)
                    .foregroundStyle(CalmColor.ink)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier(AccessibilityID.addTags)
            }

            CalmDivider(leadingInset: 16, trailingInset: 16)

            HStack {
                Text("Parameters")
                    .font(.subheadline)
                    .foregroundStyle(CalmColor.secondary)
                Spacer()
                Text(parametersSummary)
                    .font(.subheadline)
                    .foregroundStyle(CalmColor.ink)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private var saveButton: some View {
        Button("Add Account", action: save)
            .buttonStyle(.calmPrimary)
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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

    private func save() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = String(localized: "Name cannot be empty")
            return
        }
        do {
            guard let editor = app.editor else { throw AccountEditorError.locked }
            try editor.add(
                name: name,
                issuer: issuer.trimmingCharacters(in: .whitespacesAndNewlines),
                secret: parsed.secret,
                digits: parsed.digits,
                period: parsed.period,
                algorithm: parsed.algorithm,
                type: parsed.type,
                counter: parsed.counter,
                steam: parsed.steam,
                tags: parsedTags,
                isFavorite: isFavorite
            )
            onSaved()
            dismiss()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
