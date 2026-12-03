//
//  LoginViewModel.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 27.04.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation
import LocalAuthentication
import SwiftUI
@MainActor
class LoginViewModel: ObservableObject {
    @Published var isEnablelocalKeychain: Bool = true
    @Published var isEnableCloudSync: Bool = true
    @Published var cloudSyncAvailable: Bool = true
    @Published var enteredPassword: String = ""
    @Published var enteredPasswordSecond = ""
    @Published var errorDiscription: errorType? = nil
    @Published var showCloudLoadedAlert: Bool = false
    @Published var isUnlocking: Bool = false
    @Published var isLegacyVault: Bool = false
    @Published private(set) var needsRecovery = false
    
    /// The owner. Unlocking moves `app.phase` to `.unlocked`.
    private let app: AppModel
    
    @Published var publicEncryptData: PublicEncryptData? = nil
    private var cloudHeader: VaultHeader?
    @Published var isLoadedFromCloud: Bool = false
    @Published var isFirstRun: Bool
    
    var appSettings = AppSettings()
    
    var isDisableLoginButton: Bool {
        if needsRecovery || enteredPassword.isEmpty || isUnlocking { return true }
        if isFirstRun {
            if enteredPassword != enteredPasswordSecond { return true }
            if PasswordPolicy.rejectionReason(enteredPassword) != nil { return true }
        }
        return false
    }
    
    var availableBiometricAuth: String
    var availableBiometricAuthImg: String
    
    init(app: AppModel) {
        self.app = app
        switch app.dependencies.vault.state() {
        case .needsRecovery:
            self.isFirstRun = false
            self.needsRecovery = true
        case .uninitialized:
            self.isFirstRun = true
        case .v1:
            self.isFirstRun = false
            self.isLegacyVault = true
        case .v2:
            self.isFirstRun = false
            UserDefaultsService.set(true, forKey: .alreadyInited)
        }
        
        let biometricType = LAContext.BiometricType(biometryType: app.dependencies.biometrics.biometryType)
        availableBiometricAuth = biometricType.rawValue
        availableBiometricAuthImg = biometricType.rawValue.lowercased()
        
        if isFirstRun {
            // Leftovers from a previous install survive in the Keychain; Realm is gone with the app.
            app.dependencies.keychain.reset()
            Task { await loadCloudSyncAvailable() }
            Task { await getSavedFromCloud() }
        } else {
            self.isEnablelocalKeychain = UserDefaultsService.get(key: .storageLocalKeychainEnable)
        }
    }
    
    func loginButtonAction() {
        guard !isUnlocking else { return }
        isUnlocking = true
        let password = enteredPassword
        let saveKey = isEnablelocalKeychain
        let firstRun = isFirstRun
        let enableCloud = isEnableCloudSync
        Task {
            defer { isUnlocking = false }
            do {
                try await app.unlock(password: password, saveKey: saveKey, enforcePolicy: firstRun)
                if firstRun || isLoadedFromCloud {
                    UserDefaultsService.set(saveKey, forKey: .storageLocalKeychainEnable)
                    UserDefaultsService.set(enableCloud, forKey: .cloudSync)
                }
                UserDefaultsService.set(true, forKey: .alreadyInited)
                self.isLegacyVault = false
                self.enteredPassword = ""
                self.enteredPasswordSecond = ""
                if firstRun && enableCloud, case .v2(let header) = app.dependencies.vault.state() {
                    _ = try? await app.dependencies.cloud.claimVaultHeader(header)
                    app.dependencies.sync.start(pull: false)
                }
            } catch let error as VaultUnlockError {
                self.present(error)
            } catch {
                self.errorDiscription = .init(error: .cannotCreateCore2FA)
            }
        }
    }
    
    func onAppear() {
        tryBiometricAuth()
    }
    
    func deleteCloudData() {
        Task {
            guard canRestoreIntoEmptyVault() else { return }
            try? await app.dependencies.cloud.deleteAllAccounts()
            try? await app.dependencies.cloud.deleteAllVaultMetadata()
        }
    }
    
    func restoreCloudData() {
        guard canRestoreIntoEmptyVault() else { return }
        if let header = cloudHeader {
            do {
                try app.dependencies.storage.saveVaultHeader(header)
            } catch {
                present(.needsRecovery)
                return
            }
        } else if let publicED = publicEncryptData {
            app.dependencies.keychain.apply(publicED)
            isLegacyVault = true
        } else {
            return
        }
        UserDefaultsService.set(true, forKey: .cloudSync)
        
        isEnableCloudSync = true
        isFirstRun = false
        isLoadedFromCloud = true
        
        app.dependencies.sync.start(pull: true)
    }
    
    private func canRestoreIntoEmptyVault() -> Bool {
        guard case .uninitialized = app.dependencies.vault.state() else {
            present(.needsRecovery)
            return false
        }
        return true
    }

    private func present(_ error: VaultUnlockError) {
        if case .needsRecovery = app.dependencies.vault.state() {
            needsRecovery = true
            isFirstRun = false
        }
        errorDiscription = .from(error)
    }

    func disableCloud() {
        isEnableCloudSync = false
        cloudSyncAvailable = false
    }
    
    
    func tryBiometricAuth() {
        guard !needsRecovery, !isFirstRun, !isUnlocking, !isLegacyVault, !availableBiometricAuth.isEmpty else { return }
        
        Task { @MainActor in
            do {
                try await app.unlockWithBiometrics()
            } catch VaultUnlockError.needsPassword {
                self.isLegacyVault = true
            } catch let error as VaultUnlockError {
                self.present(error)
            } catch {
                _debugPrint("Biometric error: \(error)")
            }
        }
    }
    
    func importHandler(_ result: Bool) {
        if result {
            isFirstRun = false
            isEnablelocalKeychain = UserDefaultsService.get(key: .storageLocalKeychainEnable)
            tryBiometricAuth()
        }
    }
    
    private func getSavedFromCloud() async {
        let header = try? await app.dependencies.cloud.fetchVaultHeader()
        let legacy = try? await app.dependencies.cloud.fetchPublicEncryptData()
        guard header != nil || legacy?.isEmpty == false,
              case .uninitialized = app.dependencies.vault.state() else { return }
        cloudHeader = header
        publicEncryptData = legacy?.first
        showCloudLoadedAlert = true
    }

    private func loadCloudSyncAvailable() async {
        let result = try? await app.dependencies.cloud.checkAccountStatus()
        guard let result = result else { return }
        await MainActor.run {
            cloudSyncAvailable = (result == .available)
            isEnableCloudSync = cloudSyncAvailable
        }
    }
}

extension LoginViewModel {
    struct errorType: Identifiable {
        enum errorTypeEnum {
            case passwordIncorrect
            case thisFileNotExist
            case passwordDontMatch
            case keyNotSaved
            case cannotCreateCore2FA
            case needsRecovery
            case weakPassword
            case vault
        }
        
        let id = UUID()
        let error: errorTypeEnum
        var message: String? = nil

        init(error: errorTypeEnum, message: String? = nil) {
            self.error = error
            self.message = message
        }

        static func from(_ error: VaultUnlockError) -> errorType {
            switch error {
            case .wrongPassword:
                return errorType(error: .passwordIncorrect)
            case .needsRecovery, .incompleteVault:
                return errorType(error: .needsRecovery)
            case .weakPassword(let message):
                return errorType(error: .weakPassword, message: message)
            case .keyNotSaved:
                return errorType(error: .keyNotSaved)
            case .cryptoFailure:
                return errorType(error: .cannotCreateCore2FA)
            case .needsPassword, .cloudUnavailable, .headerConflict:
                return errorType(error: .vault, message: error.userFacingMessage)
            }
        }
    }
}
