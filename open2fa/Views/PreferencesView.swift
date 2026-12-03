//
//  PreferencesView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 17.06.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI

struct PreferencesView: View {
    @AppStorage(AppSettings.SettingsKeys.lockTimeout.rawValue) var lockTimeout: Double = 60.0
    @Environment(AppModel.self) private var app

    var body: some View {
        if let settings = app.settings {
            PreferencesForm(settings: settings)
        }
    }
}

private struct PreferencesForm: View {
    @AppStorage(AppSettings.SettingsKeys.lockTimeout.rawValue) var lockTimeout: Double = 60.0
    @Environment(AppModel.self) private var app
    @Bindable var settings: SettingsModel
    @AppStorage("cloudSync") private var cloudEnabled = false
    @State private var chosenForDelete: AccountCurrentCode? = nil
    @State private var showOpenImport = false
    
    var body: some View {
            Form {
                Section(header: Text("Settings")) {
                    NavigationLink(destination: ExportView(app: app), label: { Text("Export") })
                        .accessibilityIdentifier("prefs.export")
                    NavigationLink(destination: ImportView(app: app, merge: true, importedSuccessfully: { _ in })) { Text("Import") }
                        .accessibilityIdentifier("prefs.import")
                    Toggle(isOn: $settings.isEnableLocalKeychain) {
                        Text("Enable FaceID / TouchID")
                    }
                    .onChange(of: settings.isEnableLocalKeychain) { value in
                        settings.onChangeLocalKeychain(value)
                    }
                    .accessibilityIdentifier("prefs.biometric")
                    NavigationLink(destination: ChangePasswordView()) {
                        Text("Change password")
                    }
                    .accessibilityIdentifier("prefs.changePassword")
                    if settings.showKeychainText {
                        Text("Please, restart app and enter password to appear change")
                            .foregroundColor(.secondary)
                    }
                    
                    Toggle(isOn: Binding(get: { cloudEnabled && settings.isEnableCloudSync }, set: { value in settings.onChangeCloudSync(value) })) {
                        Text("Sync on this device")
                    }
                    .disabled(!settings.cloudSyncAvailable || settings.cloudBusy)
                    .accessibilityIdentifier("prefs.sync")
                    if settings.isEnableCloudSync || settings.isCloudAlreadyUsed {
                        Button("Delete data from iCloud", role: .destructive) {
                            settings.showDeleteCloudConfirm = true
                        }
                        .accessibilityIdentifier("prefs.deleteCloud")
                    }
                    
                    if cloudEnabled && settings.isEnableCloudSync {
                        Text(settings.syncStatusText)
                            .accessibilityIdentifier("prefs.syncStatus")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Toggle("Hide codes until tapped", isOn: Binding(get: { settings.hideCodesUntilTap }, set: { settings.setHideCodes($0) }))
                        .accessibilityIdentifier("prefs.hideCodes")
                    Toggle("Show account names on the widget", isOn: Binding(get: { settings.widgetNamesEnabled }, set: { settings.setWidgetNames($0) }))
                        .accessibilityIdentifier("prefs.widgetNames")
                    Toggle("Allow AutoFill", isOn: Binding(get: { settings.autofillEnabled }, set: { settings.setAutofill($0) }))
                        .accessibilityIdentifier("prefs.autofill")
                    NavigationLink(destination: TimeoutSettingsView()) {
                        HStack {
                            Text("Session timeout")
                            Spacer()
                            Text(lockTimeout == 0.0 ? "Immediately" : (lockTimeout >= 60 ? "\(Int(lockTimeout / 60)) min." : "\(Int(lockTimeout)) sec."))
                        }
                    }
                    .accessibilityIdentifier("prefs.timeout")
                    
                    NavigationLink(
                        destination: CreditsView(),
                        label: {
                            Text("Credits")
                        })
                    .accessibilityIdentifier("prefs.credits")
                }
                Section(header: Text("Share & Edit"), footer:
                    Group {
                    #if os(iOS) && !targetEnvironment(macCatalyst)
                        Text("Tap to share or edit, swipe from right edge to the left to ")
                        +
                        Text("delete").foregroundColor(.red)
                    #endif
                }.layoutPriority(1)
                ) {
                    ForEach(Array(app.codes.codes.enumerated()), id: \.element) { index, c in
                        HStack {
                            VStack(alignment: .leading) {
                                if c.issuer.isNotEmpty() {
                                    Text(c.issuer)
                                }
                                Text(c.name)
                                Text(self.getWrappedDate(date: c.creation_date))
                                    .foregroundColor(.secondary)
                                    .padding(.trailing, 10)
                            }
                            Spacer()
                            NavigationLink(
                                destination:
                                    EditCodeView(service: c),
                                label: {
                                    Image(systemName: "square.and.pencil")
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 20)
                            }).frame(width: 40)
                        }
                        .swipeActions {
                            Button(action: {
                                callAlert(at: index)
                            }) {
                                Text("Delete")
                            }
                            .tint(.red)
                        }
                    }
                }
            }
#if os(iOS) && !targetEnvironment(macCatalyst)
            .padding([.top], 1)
#endif
            .navigationBarTitle("Preferences", displayMode: .inline)
            .alert(item: $chosenForDelete, content: deletionAlert)
            .alert("iCloud already has a vault",
                   isPresented: $settings.showCloudChoiceAlert,
                   actions: {
                Button("Cancel", role: .cancel) { }
                if settings.cloudMergeAllowed {
                    Button("Merge with iCloud") { settings.mergeWithCloud() }
                } else {
                    Button("Restore from iCloud") { settings.explainRestore() }
                }
                Button("Replace data in iCloud", role: .destructive) { settings.showReplaceCloudConfirm = true }
            }, message: {
                Text(settings.cloudMergeAllowed
                     ? "Merge downloads this vault and uploads accounts from this device. Replace deletes iCloud data on every device, then uploads this device."
                     : "This iCloud vault uses a different encryption key. You can restore it on an empty device or replace it with this vault.")
            })
            .alert("Enter the iCloud vault password", isPresented: $settings.showCloudPassword) {
                SecureField("Password", text: $settings.cloudPassword)
                Button("Cancel", role: .cancel) { settings.cloudPassword = "" }
                Button("Connect") { settings.mergeWithCloud() }
            }
            .alert("Replace data in iCloud?", isPresented: $settings.showReplaceCloudConfirm) {
                Button("Cancel", role: .cancel) { }
                Button("Replace data in iCloud", role: .destructive) { settings.replaceCloudAndEnable() }
            } message: {
                Text("Data will disappear on all devices.")
            }
            .alert("Delete data from iCloud?",
                   isPresented: $settings.showDeleteCloudConfirm,
                   actions: {
                Button("Cancel", role: .cancel, action: {})
                Button("Delete from iCloud", role: .destructive, action: settings.deleteRemoteData)
            }, message: {
                Text("Data will disappear on all devices.")
            })
            .alert("Error",
                   isPresented: Binding(get: { settings.cloudErrorMessage != nil },
                                        set: { if !$0 { settings.cloudErrorMessage = nil } }),
                   actions: { Button("OK", role: .cancel, action: { settings.cloudErrorMessage = nil }) },
                   message: { Text(settings.cloudErrorMessage ?? "") })
    }
    
    func deletionAlert(_ codeDelete: AccountCurrentCode) -> Alert {
        Alert(title: Text("Are you sure want to delete \(codeDelete.name)?"),
              message: Text("This action is irreversible"),
              primaryButton:
                .destructive(Text("Delete"), action: {
                    self.app.editor?.delete(id: codeDelete.id)
                    self.chosenForDelete = nil
                }),
                secondaryButton: .cancel())
    }
    
    func callAlert(at offset: Int) {
        self.chosenForDelete = app.codes.codes[offset]
    }
    
    func getWrappedDate(date: Date) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .short
        dateFormatter.timeStyle = .short
        return dateFormatter.string(from: date)
    }
}

extension String {
    func isNotEmpty() -> Bool {
        !self.isEmpty
    }
}

struct ChangePasswordView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var current = ""
    @State private var newPassword = ""
    @State private var confirm = ""
    @State private var errorMessage: String?
    @State private var working = false
    @FocusState private var field: Field?
    private enum Field { case current, new, confirm }

    private var canSubmit: Bool {
        !(working || current.isEmpty || newPassword != confirm || PasswordPolicy.rejectionReason(newPassword) != nil)
    }

    var body: some View {
        Form {
            Section {
                SecureField("Current password", text: $current)
                    .accessibilityIdentifier("changePassword.current")
                    .focused($field, equals: .current).submitLabel(.next).onSubmit { field = .new }
                SecureField("New password", text: $newPassword)
                    .accessibilityIdentifier("changePassword.new")
                    .focused($field, equals: .new).submitLabel(.next).onSubmit { field = .confirm }
                SecureField("Confirm new password", text: $confirm)
                    .accessibilityIdentifier("changePassword.confirm")
                    .focused($field, equals: .confirm).submitLabel(.go).onSubmit { if canSubmit { submit() } }
                if !newPassword.isEmpty, let reason = PasswordPolicy.rejectionReason(newPassword) {
                    Text(LocalizedStringKey(reason))
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            Section {
                Button(action: submit, label: {
                    HStack {
                        Spacer()
                        if working {
                            ProgressView()
                        } else {
                            Text("Change password")
                        }
                        Spacer()
                    }
                })
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
                .accessibilityIdentifier("changePassword.submit")
            }
        }
        .autofocus($field, .current)
        .navigationBarTitle("Change password", displayMode: .inline)
        .alert(isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Alert(title: Text("Error"), message: Text(errorMessage ?? ""), dismissButton: .default(Text("OK")))
        }
    }

    private func submit() {
        guard !working else { return }
        working = true
        let currentPassword = current
        let replacement = newPassword
        Task {
            do {
                try await app.settings?.changePassword(current: currentPassword, newPassword: replacement)
                dismiss()
            } catch let error as VaultUnlockError {
                errorMessage = error.userFacingMessage
            } catch {
                errorMessage = "Unexpected error"
            }
            working = false
        }
    }
}

extension VaultUnlockError {
    var userFacingMessage: String {
        switch self {
        case .wrongPassword:
            return NSLocalizedString("Password is incorrect", comment: "")
        case .weakPassword(let key):
            return NSLocalizedString(key, comment: "")
        case .needsRecovery:
            return NSLocalizedString("Vault check data is missing. Restore from an export instead of creating a new password.", comment: "")
        case .incompleteVault:
            return NSLocalizedString("Could not decrypt every account. Encryption was not changed.", comment: "")
        case .keyNotSaved:
            return NSLocalizedString("Please enter your password for further login with Face ID", comment: "")
        case .cryptoFailure:
            return NSLocalizedString("Unexpected error", comment: "")
        case .needsPassword:
            return NSLocalizedString("Enter your password once to upgrade encryption", comment: "")
        case .cloudUnavailable:
            return NSLocalizedString("iCloud is unreachable. Connect to the internet to continue.", comment: "")
        case .passwordChangePending:
            return NSLocalizedString("The password change is pending. Reopen Open2FA while connected to iCloud and enter the new password.", comment: "")
        case .headerConflict:
            return NSLocalizedString("Another device changed the password first. Try again.", comment: "")
        }
    }
}

struct PreferencesView_Previews: PreviewProvider {
    static var previews: some View {
        return PreferencesView().environment(AppModel.preview())
    }
}
