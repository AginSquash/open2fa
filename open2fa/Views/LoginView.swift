//
//  LoginView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 17.06.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import LocalAuthentication
import SwiftUI

struct LoginView: View {
    @StateObject private var vm: LoginViewModel
    private let app: AppModel

    @State private var usePasswordMode = false
    @State private var requestedBiometrics = false
    @State private var inlinePasswordError: String?

    init(app: AppModel) {
        self.app = app
        _vm = StateObject(wrappedValue: LoginViewModel(app: app))
    }

    private var canUseBiometrics: Bool {
        vm.isEnablelocalKeychain
            && !vm.isLoadedFromCloud
            && !vm.isLegacyVault
            && !vm.availableBiometricAuth.isEmpty
    }

    private var modalAlertBinding: Binding<LoginViewModel.errorType?> {
        Binding(
            get: {
                guard let err = vm.errorDiscription, err.error != .passwordIncorrect else {
                    return nil
                }
                return err
            },
            set: { newValue in
                if newValue == nil {
                    vm.errorDiscription = nil
                }
            }
        )
    }

    var body: some View {
        NavigationStack {
            Group {
                if vm.needsRecovery {
                    VaultRecoveryView(onRetry: vm.retryStartup)
                } else if vm.isFirstRun {
                    OnboardingFlowView(vm: vm, app: app)
                } else if canUseBiometrics && !usePasswordMode {
                    UnlockView(biometry: vm.availableBiometricAuth, accountCount: vm.lockedAccountCount,
                               onRetry: vm.tryBiometricAuth, onUsePassword: { usePasswordMode = true })
                    .task(id: app.isSceneActive) {
                        guard app.isSceneActive, !requestedBiometrics else { return }
                        requestedBiometrics = true
                        vm.tryBiometricAuth()
                    }
                } else {
                    PasswordUnlockView(
                        vm: vm,
                        canUseBiometrics: canUseBiometrics,
                        inlineError: inlinePasswordError,
                        onClearInlineError: {
                            inlinePasswordError = nil
                            if vm.errorDiscription?.error == .passwordIncorrect {
                                vm.errorDiscription = nil
                            }
                        },
                        onSwitchToBiometrics: {
                            inlinePasswordError = nil
                            usePasswordMode = false
                            vm.tryBiometricAuth()
                        }
                    )
                }
            }
        }
        .tint(CalmColor.ink)
        .onChange(of: vm.errorDiscription?.id) { _, _ in
            guard let err = vm.errorDiscription else { return }
            if err.error == .passwordIncorrect {
                inlinePasswordError = String(localized: "Password is incorrect")
                vm.enteredPassword = ""
                usePasswordMode = true
            }
        }
        .onChange(of: vm.isLoadedFromCloud) { _, loaded in
            if loaded {
                usePasswordMode = true
                inlinePasswordError = nil
            }
        }
        .alert(item: modalAlertBinding, content: getErrorAlert)
        .sheet(isPresented: $vm.showCloudLoadedAlert) {
            CloudImportView(
                deleteAction: vm.deleteCloudData,
                restoreAction: vm.restoreCloudData,
                disableAction: vm.disableCloud
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private func getErrorAlert(_ error: LoginViewModel.errorType) -> Alert {
        let message: String
        let action: () -> Void

        switch error.error {
        case .passwordDontMatch:
            message = "Passwords don't match"
            action = {
                vm.enteredPassword = ""
                vm.enteredPasswordSecond = ""
            }
        case .passwordIncorrect:
            message = "Password is incorrect"
            action = {
                vm.enteredPassword = ""
            }
        case .keyNotSaved:
            message = "Please enter your password for further login with Face ID"
            action = {
                usePasswordMode = true
            }
        case .needsRecovery:
            message = "Vault check data is missing. Restore from an export instead of creating a new password."
            action = {}
        case .vault:
            message = error.message ?? "Unexpected error"
            action = {}
        case .weakPassword:
            message = error.message ?? "Password must be at least 12 characters"
            action = {
                vm.enteredPassword = ""
                vm.enteredPasswordSecond = ""
            }
        default:
            message = "Unexpected error"
            action = {
                vm.enteredPassword = ""
            }
        }

        return Alert(
            title: Text("Error"),
            message: Text(NSLocalizedString(message, comment: message)),
            dismissButton: .default(Text("Retry"), action: action)
        )
    }
}

struct PasswordEnterView_Previews: PreviewProvider {
    static var previews: some View {
        LoginView(app: AppModel(dependencies: .preview()))
    }
}
