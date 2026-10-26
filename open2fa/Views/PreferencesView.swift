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
    
    @EnvironmentObject var core_driver: Core2FA_ViewModel
    @StateObject private var viewModel = PreferencesViewModel()
    
    @State private var chosenForDelete: AccountCurrentCode? = nil
    
    var body: some View {
            Form {
                Section(header: Text("Settings")) {
                    NavigationLink(destination: ExportView().environmentObject(core_driver), label: { Text("Export") })
                    Toggle(isOn: $viewModel.isEnableLocalKeychain) {
                        Text("Enable FaceID / TouchID")
                    }
                    .onChange(of: viewModel.isEnableLocalKeychain) { value in
                        viewModel.onChangeLocalKeychain(value, core: core_driver)
                    }
                    NavigationLink(destination: ChangePasswordView().environmentObject(core_driver)) {
                        Text("Change password")
                    }
                    if viewModel.showKeychainText {
                        Text("Please, restart app and enter password to appear change")
                            .foregroundColor(.secondary)
                    }
                    
                    Toggle(isOn: $viewModel.isEnableCloudSync) {
                        Text("Sync on this device")
                    }
                    .onChange(of: viewModel.isEnableCloudSync) { value in
                        viewModel.onChangeCloudSync(value, core: core_driver)
                    }
                    .disabled(!viewModel.cloudSyncAvailable)
                    if viewModel.isEnableCloudSync || viewModel.isCloudAlreadyUsed {
                        Button("Delete data from iCloud", role: .destructive) {
                            viewModel.showDeleteCloudConfirm = true
                        }
                    }
                    
                    NavigationLink(destination: TimeoutSettingsView()) {
                        HStack {
                            Text("Session timeout")
                            Spacer()
                            Text(lockTimeout == 0.0 ? "Immediately" : (lockTimeout >= 60 ? "\(Int(lockTimeout / 60)) min." : "\(Int(lockTimeout)) sec."))
                        }
                    }
                    
                    NavigationLink(
                        destination: CreditsView(),
                        label: {
                            Text("Credits")
                        })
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
                    ForEach(Array(core_driver.codes.enumerated()), id: \.element) { index, c in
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
                                    EditCodeView(service: c)
                                    .environmentObject(core_driver),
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
                   isPresented: $viewModel.showCloudChoiceAlert,
                   actions: {
                Button("Cancel", role: .cancel, action: viewModel.toggleBackCloud)
                if viewModel.cloudMergeAllowed {
                    Button("Merge with iCloud") { viewModel.mergeWithCloud(core: core_driver) }
                }
                Button("Replace data in iCloud", role: .destructive, action: viewModel.replaceCloudAndEnable)
            }, message: {
                Text(viewModel.cloudMergeAllowed
                     ? "Merge downloads this vault and uploads accounts from this device. Replace deletes iCloud data on every device, then uploads this device."
                     : "This iCloud vault was created with a different password. Merging would mix two vaults. You can only replace the data in iCloud.")
            })
            .alert("Delete data from iCloud?",
                   isPresented: $viewModel.showDeleteCloudConfirm,
                   actions: {
                Button("Cancel", role: .cancel, action: {})
                Button("Delete from iCloud", role: .destructive, action: viewModel.deleteRemoteData)
            }, message: {
                Text("Data will disappear on all devices.")
            })
            .alert("Error",
                   isPresented: Binding(get: { viewModel.cloudErrorMessage != nil },
                                        set: { if !$0 { viewModel.cloudErrorMessage = nil } }),
                   actions: { Button("OK", role: .cancel, action: { viewModel.cloudErrorMessage = nil }) },
                   message: { Text(viewModel.cloudErrorMessage ?? "") })
    }
    
    func deletionAlert(_ codeDelete: AccountCurrentCode) -> Alert {
        Alert(title: Text("Are you sure want to delete \(codeDelete.name)?"),
              message: Text("This action is irreversible"),
              primaryButton:
                .destructive(Text("Delete"), action: {
                    self.core_driver.deleteService(uuid: codeDelete.id )
                    self.chosenForDelete = nil
                }),
                secondaryButton: .cancel())
    }
    
    func callAlert(at offset: Int) {
        self.chosenForDelete = core_driver.codes[offset]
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
    @EnvironmentObject var core: Core2FA_ViewModel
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
                    .focused($field, equals: .current).submitLabel(.next).onSubmit { field = .new }
                SecureField("New password", text: $newPassword)
                    .focused($field, equals: .new).submitLabel(.next).onSubmit { field = .confirm }
                SecureField("Confirm new password", text: $confirm)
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
                try await core.changePassword(current: currentPassword, newPassword: replacement)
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
        case .headerConflict:
            return NSLocalizedString("Another device changed the password first. Try again.", comment: "")
        }
    }
}

struct PreferencesView_Previews: PreviewProvider {
    static var previews: some View {
        let core_driver = Core2FA_ViewModel.TestModel
        
        return PreferencesView().environmentObject(core_driver)
    }
}
