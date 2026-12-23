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
    @State private var requestedBiometrics: Bool
    @State private var inlinePasswordError: String?

    init(app: AppModel, automaticallyUnlock: Bool = true) {
        self.app = app
        // After an explicit lock, wait for the user to request authentication.
        _requestedBiometrics = State(initialValue: !automaticallyUnlock)
        _vm = StateObject(wrappedValue: LoginViewModel(app: app))
    }

    private var canUseBiometrics: Bool {
        vm.isEnablelocalKeychain
            && !vm.isLoadedFromCloud
            && !vm.isLegacyVault
            && !vm.availableBiometricAuth.isEmpty
    }

    // Only the foreground presenter can show an alert. During setup the
    // cloud sheet stays on screen until its operation succeeds.
    private func modalAlertBinding(cloudSheet: Bool = false) -> Binding<LoginViewModel.errorType?> {
        Binding(
            get: {
                guard vm.showCloudLoadedAlert == cloudSheet,
                      let err = vm.errorDiscription, err.error != .passwordIncorrect else {
                    return nil
                }
                return err
            },
            set: { newValue in
                if newValue == nil, vm.showCloudLoadedAlert == cloudSheet {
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
                inlinePasswordError = L10n.Password.incorrect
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
        .alert(item: modalAlertBinding(), content: getErrorAlert)
        .sheet(isPresented: $vm.showCloudLoadedAlert) {
            CloudImportView(
                isWorking: vm.isUnlocking,
                deleteAction: vm.deleteCloudData,
                restoreAction: vm.restoreCloudData,
                disableAction: vm.disableCloud
            )
            .alert(item: modalAlertBinding(cloudSheet: true)) { failure in
                Alert(title: Text(L10n.Cloud.title), message: Text(failure.message ?? L10n.Common.unexpectedError),
                      dismissButton: .default(Text(L10n.Common.ok)))
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
    }

    private func getErrorAlert(_ error: LoginViewModel.errorType) -> Alert {
        let message: String
        let action: () -> Void

        switch error.error {
        case .cloudRestoreChanged:
            return Alert(
                title: Text(L10n.Cloud.title),
                message: Text(L10n.Cloud.restoreChanged),
                dismissButton: .default(Text(L10n.Common.ok), action: vm.cancelCloudRestore)
            )
        case .cloudUpgrade:
            return upgradeAlert(error, retryTitle: L10n.Common.retry) { vm.loginButtonAction() }
        case .cloudPasswordChanged:
            return upgradeAlert(error, retryTitle: L10n.Cloud.enterNewPassword, retry: vm.enterChangedPassword)
        case .passwordDontMatch:
            message = L10n.Password.mismatch
            action = {
                vm.enteredPassword = ""
                vm.enteredPasswordSecond = ""
            }
        case .passwordIncorrect:
            message = L10n.Password.incorrect
            action = {
                vm.enteredPassword = ""
            }
        case .keyNotSaved:
            message = L10n.Unlock.enableAgain
            action = {
                usePasswordMode = true
            }
        case .needsRecovery:
            message = error.message ?? VaultUnlockError.needsRecovery.userFacingMessage
            action = {}
        case .vault:
            message = error.message ?? L10n.Common.unexpectedError
            action = {}
        case .weakPassword:
            message = error.message ?? L10n.Password.tooShort
            action = {
                vm.enteredPassword = ""
                vm.enteredPasswordSecond = ""
            }
        default:
            message = L10n.Common.unexpectedError
            action = {
                vm.enteredPassword = ""
            }
        }

        return Alert(
            title: Text(L10n.Common.error),
            message: Text(message),
            dismissButton: .default(Text(L10n.Common.retry), action: action)
        )
    }
}

private extension LoginView {
    /// iCloud problems must not lock a v1 vault that the entered password already opens.
    func upgradeAlert(_ error: LoginViewModel.errorType, retryTitle: String, retry: @escaping () -> Void) -> Alert {
        Alert(
            title: Text(L10n.Cloud.title),
            message: Text(error.message ?? L10n.Common.unexpectedError),
            primaryButton: .default(Text(retryTitle), action: retry),
            secondaryButton: .default(Text(L10n.Cloud.continueWithoutSync), action: vm.upgradeWithoutCloud)
        )
    }
}

struct PasswordEnterView_Previews: PreviewProvider {
    static var previews: some View {
        LoginView(app: AppModel(dependencies: .preview()))
    }
}
