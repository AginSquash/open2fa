import SwiftUI

/// Calm Vault account editor (`Col 15 · Edit Account`).
/// Preserves all fields (`name`, `issuer`, `tags`, `isFavorite`, `icon`, `digits`, `period`, `algorithm`, `steam`).
struct EditAccountView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    let service: AccountCurrentCode
    var presentedAsSheet: Bool = false

    @State private var originalRow: AccountRecord?
    @State private var name: String
    @State private var issuer: String
    @State private var icon: String?
    @State private var digits: Int
    @State private var period: Int
    @State private var algorithm: OTPHashAlgorithm
    @State private var tagsText: String
    @State private var isFavorite: Bool
    @State private var steam: Bool

    @State private var showOTPParameters = false
    @State private var showIconPicker = false
    @State private var confirmDelete = false
    @State private var errorMessage: String?

    @FocusState private var field: Field?
    private enum Field { case issuer, name, tags }

    init(service: AccountCurrentCode, presentedAsSheet: Bool = false) {
        self.service = service
        self.presentedAsSheet = presentedAsSheet
        _originalRow = State(wrappedValue: service.source)
        _name = State(wrappedValue: service.name)
        _issuer = State(wrappedValue: service.issuer)
        _icon = State(wrappedValue: service.icon)
        _digits = State(wrappedValue: service.digits)
        _period = State(wrappedValue: service.period)
        _algorithm = State(wrappedValue: service.algorithm)
        _tagsText = State(wrappedValue: service.tags.joined(separator: ", "))
        _isFavorite = State(wrappedValue: service.isFavorite)
        _steam = State(wrappedValue: service.steam)
    }

    private var parsedTags: [String] {
        tagsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            ScrollView {
                VStack(spacing: CalmLayout.sectionSpacing) {
                    iconSection
                    identityCard
                    organizationCard
                    otpParametersCard
                    deleteCard
                }
                .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
        }
        .navigationTitle("Edit")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if presentedAsSheet {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
                    .font(.body.weight(.semibold))
                    .accessibilityIdentifier(AccessibilityID.editSave)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .tint(CalmColor.ink)
        .autofocus($field, .name)
        .sheet(isPresented: $showIconPicker) {
            IconPickerSheet(issuer: issuer, name: name, selectedIcon: $icon)
        }
        .alert("Error!", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .alert("Are you sure want to delete \(name)?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive, action: deleteAccount)
        } message: {
            Text("This action is irreversible")
        }
    }

    private var iconSection: some View {
        VStack(spacing: 10) {
            ServiceBadgeView(issuer: issuer, name: name, customIcon: icon, style: .hero)

            Button("Choose icon") {
                showIconPicker = true
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(CalmColor.ink)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .calmGlassCapsule(interactive: true)
            .buttonStyle(.plain)
            .accessibilityIdentifier(AccessibilityID.editPickIcon)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private var identityCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)) {
            labeledRow(title: "Service") {
                TextField("Issuer", text: $issuer)
                    .font(.body)
                    .foregroundStyle(CalmColor.ink)
                    .focused($field, equals: .issuer)
                    .submitLabel(.next)
                    .onSubmit { field = .name }
                    .accessibilityIdentifier(AccessibilityID.editIssuer)
            }

            CalmDivider(leadingInset: 16, trailingInset: 16)

            labeledRow(title: "Account") {
                TextField("Name", text: $name)
                    .font(.body)
                    .foregroundStyle(CalmColor.ink)
                    .focused($field, equals: .name)
                    .submitLabel(.done)
                    .onSubmit(save)
                    .accessibilityIdentifier(AccessibilityID.editName)
            }
        }
    }

    private var organizationCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tags")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(CalmColor.secondary)

                    if !parsedTags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(parsedTags, id: \.self) { tag in
                                    HStack(spacing: 4) {
                                        Text(tag)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(CalmColor.ink)
                                        Button {
                                            removeTag(tag)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(CalmColor.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(String(format: String(localized: "Remove %@"), tag))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(CalmColor.surfaceSubtle, in: Capsule())
                                }
                            }
                        }
                    }

                    TextField("Tags", text: $tagsText)
                        .font(.body)
                        .foregroundStyle(CalmColor.ink)
                        .focused($field, equals: .tags)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier(AccessibilityID.editTags)
                }

                CalmDivider(leadingInset: 0, trailingInset: 0)

                Toggle("Pin to top", isOn: $isFavorite)
                    .font(.body)
                    .foregroundStyle(CalmColor.ink)
                    .tint(CalmColor.ink)
                    .accessibilityIdentifier(AccessibilityID.editFavorite)
            }
        }
    }

    private var otpParametersCard: some View {
        CalmCard(contentPadding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
            DisclosureGroup("OTP Parameters", isExpanded: $showOTPParameters) {
                VStack(spacing: 12) {
                    CalmDivider(leadingInset: 0, trailingInset: 0)
                        .padding(.top, 8)

                    if service.type == .TOTP {
                        Toggle("Steam Guard", isOn: $steam)
                            .tint(CalmColor.ink)
                    }

                    if !steam {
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
                        }

                        if service.type == .TOTP {
                            Stepper(value: $period, in: 1...300) {
                                Text("Period: \(period) s")
                                    .foregroundStyle(CalmColor.ink)
                            }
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
                        }
                    }
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(CalmColor.ink)
            .tint(CalmColor.secondary)
        }
    }

    private var deleteCard: some View {
        Button("Delete account") {
            confirmDelete = true
        }
        .buttonStyle(.calmDestructiveCard)
        .accessibilityIdentifier(AccessibilityID.editDelete)
    }

    private func labeledRow<Content: View>(title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(CalmColor.secondary)
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func removeTag(_ tag: String) {
        let remaining = parsedTags.filter { $0.localizedCaseInsensitiveCompare(tag) != .orderedSame }
        tagsText = remaining.joined(separator: ", ")
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty {
            errorMessage = String(localized: "Name cannot be empty")
            return
        }
        guard let editor = app.editor else {
            errorMessage = AccountEditorError.locked.localizedDescription
            return
        }
        guard var account = app.codes.accountData(id: service.id) else {
            errorMessage = AccountEditorError.notFound.localizedDescription
            return
        }
        let original = account
        account.name = name
        account.issuer = issuer.trimmingCharacters(in: .whitespacesAndNewlines)
        account.icon = icon
        account.digits = digits
        account.period = period
        account.algorithm = algorithm
        account.steam = steam
        account.isFavorite = isFavorite
        account.tags = parsedTags

        do {
            if account != original {
                try editor.edit(account, replacing: originalRow)
            }
            dismiss()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func deleteAccount() {
        do {
            guard let editor = app.editor else { throw AccountEditorError.locked }
            try editor.delete(id: service.id, replacing: originalRow)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
