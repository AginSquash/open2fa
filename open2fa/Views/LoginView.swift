//
//  PasswordEnterView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 17.06.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI
import LocalAuthentication

struct LoginView: View {
    @StateObject private var vm: LoginViewModel
    private let app: AppModel
    @FocusState private var focus: Field?

    init(app: AppModel) {
        self.app = app
        _vm = StateObject(wrappedValue: LoginViewModel(app: app))
    }

    private enum Field { case password, confirm }

    private func submit() {
        guard !vm.isDisableLoginButton else { return }
        vm.loginButtonAction()
    }
        
    var body: some View {
        NavigationStack {
            if vm.needsRecovery {
                ContentUnavailableView {
                    Label("Vault needs recovery", systemImage: "lock.trianglebadge.exclamationmark")
                } description: {
                    Text("Open2FA could not read this vault. Reopen the app to retry. You can also restore a backup on another device.")
                } actions: {
                    Button("Retry", action: vm.retryStartup)
                }
                .accessibilityIdentifier("login.recovery")
            } else {
                loginForm
            }
        }
        .onAppear { vm.onAppear() }
        .alert(item: $vm.errorDiscription, content: getErrorAlert)
        .sheet(isPresented: $vm.showCloudLoadedAlert) {
            CloudImportView(deleteAction: vm.deleteCloudData, restoreAction: vm.restoreCloudData, disableAction: vm.disableCloud)
        }
    }

    private var loginForm: some View {
        GeometryReader { geo in
                VStack {
                        VStack(alignment: .trailing, spacing: 0) {
                             HStack {
                                 Image("LogoIcon")
                                     .resizable()
                                     .frame(width: 60, height: 60)
                                     .clipShape(RoundedRectangle(cornerRadius: 10))
                                 VStack {
                                     Text("Open2FA")
                                     .font(.title)
                                     Text("by Vlad Vrublevsky")
                                         .foregroundColor(.secondary)
                                         .font(.footnote)
                                 }
                             }
                         }
                        .frame(height: geo.size.height / 10)
                        .padding(.top, geo.size.height / 20)
                        .padding(.bottom, 10)
                    
                        Group {
                            Spacer()
                            if vm.isFirstRun {
                                Text("For start using Open2FA, create a password")
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                    .layoutPriority(1)
                                    .padding(.top, 5)
                                    .padding(.bottom, geo.size.height / 50 )
                                SecureField("Please create password", text: $vm.enteredPassword)
                                     .accessibilityIdentifier("login.password")
                                     .textFieldStyle(RoundedBorderTextFieldStyle())
                                     .focused($focus, equals: .password)
                                     .submitLabel(.next)
                                     .onSubmit { focus = .confirm }
                                SecureField("Re-enter password", text: $vm.enteredPasswordSecond)
                                     .accessibilityIdentifier("login.confirm")
                                     .textFieldStyle(RoundedBorderTextFieldStyle())
                                     .focused($focus, equals: .confirm)
                                     .submitLabel(.go)
                                     .onSubmit(submit)
                                if !vm.enteredPassword.isEmpty, let reason = PasswordPolicy.rejectionReason(vm.enteredPassword) {
                                    Text(LocalizedStringKey(reason))
                                        .font(.footnote)
                                        .foregroundColor(.secondary)
                                        .accessibilityIdentifier("login.policyHint")
                                }
                                
                                VStack {
                                    if !vm.availableBiometricAuth.isEmpty {
                                        Toggle("🔐 Enable \(vm.availableBiometricAuth)", isOn: $vm.isEnablelocalKeychain.animation(.default))
                                            .accessibilityIdentifier("login.biometricToggle")
                                    }
                                    Toggle("☁️ Enable iCloud", isOn: $vm.isEnableCloudSync)
                                        .accessibilityIdentifier("login.cloudToggle")
                                        .disabled(!vm.cloudSyncAvailable)
                                    
                                }
                            }  else {
                                Text(vm.isLoadedFromCloud ? "Enter the iCloud vault password" : "Please, enter your password")
                                    .padding(.bottom, geo.size.height / 50 )
                                SecureEntryView(
                                    text: $vm.enteredPassword,
                                    prompt: "Password",
                                    showsBiometric: vm.isEnablelocalKeychain && !vm.isLoadedFromCloud && !vm.isLegacyVault && !vm.availableBiometricAuth.isEmpty,
                                    onSubmit: submit,
                                    onBiometric: vm.tryBiometricAuth
                                )
                           
                                if (vm.isLoadedFromCloud) && (!vm.availableBiometricAuth.isEmpty) {
                                    Toggle("🔐 Enable \(vm.availableBiometricAuth)", isOn: $vm.isEnablelocalKeychain.animation(.default))
                                }
                            }
                        }.padding(.horizontal)
                        
                    VStack {
                        Button(action: vm.loginButtonAction, label: {
                            VStack {
                                if vm.isUnlocking {
                                    ProgressView()
                                } else {
                                    Text( vm.isFirstRun ? "Create" : "Unlock")
                                }
                            }
                            .padding(.top, geo.size.height / 50 )
                        })
                        .keyboardShortcut(.defaultAction)
                        .disabled(vm.isDisableLoginButton)
                        .accessibilityIdentifier("login.submit")
                                                
                        if vm.isLegacyVault {
                            Text("Enter your password once to upgrade encryption")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal)
                        }
                        Spacer()
                    }
                    
                    if vm.isFirstRun {
                            VStack {
                                Spacer(minLength: 5)
                                Text("Already used Open2fa?")
                                NavigationLink("Import") { ImportView(app: app, importedSuccessfully: vm.importHandler) }
                                    .accessibilityIdentifier("login.import")
                                    .padding(.bottom, geo.size.height / 15)
                            }
                        } else {
                            Spacer()
                                .frame(height: geo.size.height / 10)
                                .padding(.bottom, geo.size.height / 20)
                        }
                    }
                    .toolbar(.hidden, for: .navigationBar)
        }
        .autofocus($focus, .password)
        .onChange(of: vm.errorDiscription == nil) { _, isClear in
            if isClear { focus = .password }
        }
    }

    func getErrorAlert(_ error: LoginViewModel.errorType) -> Alert {
        let message: String
        let action: ()->()
        
        switch error.error {
        case .passwordDontMatch:
            message = "Passwords don't match"
            action = {
                self.vm.enteredPassword = ""
                self.vm.enteredPasswordSecond = ""
            }
        case .passwordIncorrect:
            message = "Password is incorrect"
            action = {
                self.vm.enteredPassword = ""
            }
        case .keyNotSaved:
            message = "Please enter your password for further login with Face ID"
            action = { }
        case .needsRecovery:
            message = "Vault check data is missing. Restore from an export instead of creating a new password."
            action = { }
        case .vault:
            message = error.message ?? "Unexpected error"
            action = { }
        case .weakPassword:
            message = error.message ?? "Password must be at least 12 characters"
            action = {
                self.vm.enteredPassword = ""
                self.vm.enteredPasswordSecond = ""
            }
        default:
            message = "Unexpected error"
            action = {
                self.vm.enteredPassword = ""
            }
        }
        
        return Alert(title: Text("Error"), 
                     message: Text(NSLocalizedString(message, comment: message)),
                     dismissButton: .default(Text("Retry"), action: action))
    }
    
    func getCloudAlert(_ publicED: PublicEncryptData) -> Alert {
        Alert(title: Text("iCloud data found"),
              message: Text("Restore data from iCloud and enable synchronization?"),
              primaryButton:
                .default(Text("Enable"), action: vm.restoreCloudData),
              secondaryButton: .cancel())
    }
    
}


struct SecureEntryView: View {
    @Binding var text: String
    var prompt: LocalizedStringKey
    var showsBiometric: Bool = false
    var fieldIdentifier: String = "login.password"
    var onSubmit: () -> Void
    var onBiometric: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        VStack {
            SecureField(prompt, text: $text)
                .accessibilityIdentifier(fieldIdentifier)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .submitLabel(.go)
                .onSubmit(onSubmit)
            if showsBiometric {
                Text("- or -")
                    .foregroundColor(.secondary)
                    .padding(.top, 8)
                Button(action: onBiometric) {
                    HStack {
                        Text("Retry")
                        Image(systemName: Self.biometricSymbol)
                            .resizable()
                            .frame(width: 30, height: 30)
                    }
                }
                .accessibilityIdentifier("login.biometricRetry")
            }
        }
        .autofocus($focused)
    }

    static var biometricSymbol: String {
        let raw = LAContext().biometricType.rawValue.lowercased()
        return raw.isEmpty ? "faceid" : raw
    }
}

struct PasswordEnterView_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            LoginView(app: AppModel(dependencies: .preview()))
                .previewDevice("iPhone 11")
            LoginView(app: AppModel(dependencies: .preview()))
                .previewDevice("iPhone 8")
        }
    }
}
