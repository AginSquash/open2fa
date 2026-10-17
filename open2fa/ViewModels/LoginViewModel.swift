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
import IceCream

@MainActor
class LoginViewModel: ObservableObject {
    @Published var isUnlocked: Bool = false
    @Published var isEnablelocalKeychain: Bool = true
    @Published var isEnableCloudSync: Bool = true
    @Published var cloudSyncAvailable: Bool = true
    @Published var enteredPassword: String = ""
    @Published var enteredPasswordSecond = ""
    @Published var errorDiscription: errorType? = nil
    @Published var showCloudLoadedAlert: Bool = false
    @Published var isUnlocking: Bool = false
    @Published var isLegacyVault: Bool = false
    
    @Published var core: Core2FA_ViewModel?
    
    @Published var publicEncryptData: PublicEncryptData? = nil
    private var cloudHeader: VaultHeader?
    @Published var isLoadedFromCloud: Bool = false
    @Published var isFirstRun: Bool
    
    var appSettings = AppSettings()
    
    var isDisableLoginButton: Bool {
        if enteredPassword.isEmpty || isUnlocking { return true }
        if isFirstRun {
            if enteredPassword != enteredPasswordSecond { return true }
            if PasswordPolicy.rejectionReason(enteredPassword) != nil { return true }
        }
        return false
    }
    
    var availableBiometricAuth: String
    var availableBiometricAuthImg: String
    
    init() {
        switch VaultService.state() {
        case .uninitialized:
            self.isFirstRun = !UserDefaultsService.get(key: .alreadyInited)
        case .v1:
            self.isFirstRun = false
            self.isLegacyVault = true
        case .v2:
            self.isFirstRun = false
            UserDefaultsService.set(true, forKey: .alreadyInited)
        }
        
        let biometricType = LAContext().biometricType
        availableBiometricAuth = biometricType.rawValue
        availableBiometricAuthImg = biometricType.rawValue.lowercased()
        
        if isFirstRun {
            // Leftovers from a previous install survive in the Keychain; Realm is gone with the app.
            if !StorageService.shared.hasLiveCiphertext() { KeychainService.shared.reset() }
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
                let core = try await Core2FA_ViewModel.unlock(password: password, saveKey: saveKey, enforcePolicy: firstRun)
                if firstRun || isLoadedFromCloud {
                    UserDefaultsService.set(saveKey, forKey: .storageLocalKeychainEnable)
                    UserDefaultsService.set(enableCloud, forKey: .cloudSync)
                }
                UserDefaultsService.set(true, forKey: .alreadyInited)
                self.isLegacyVault = false
                self.core = core
                self.enteredPassword = ""
                self.enteredPasswordSecond = ""
                if firstRun && enableCloud {
                    if case .v2(let header) = VaultService.state() {
                        _ = try? await CloudKitService.claimVaultHeader(header)
                    }
                    let delegate = UIApplication.shared.delegate as? AppDelegate
                    delegate?.syncEngine = SyncEngine(objects: [
                        SyncObject(type: AccountObject.self)
                    ])
                }
                pushMainView()
            } catch let error as VaultUnlockError {
                self.core = nil
                self.errorDiscription = .from(error)
            } catch {
                self.core = nil
                self.errorDiscription = .init(error: .cannotCreateCore2FA)
            }
        }
    }
    
    func onAppear() {
        tryBiometricAuth()
    }
    
    func deleteCloudData() {
        Task {
            try? await CloudKitService.deleteAllAccounts()
            try? await CloudKitService.deleteAllVaultMetadata()
        }
    }
    
    func restoreCloudData() {
        if let header = cloudHeader {
            guard (try? StorageService.shared.saveVaultHeader(header)) != nil else { return }
        } else if let publicED = publicEncryptData {
            KeychainService.shared.apply(publicED)
            isLegacyVault = true
        } else {
            return
        }
        UserDefaultsService.set(true, forKey: .cloudSync)
        
        isEnableCloudSync = true
        isFirstRun = false
        isLoadedFromCloud = true
        
        let delegate = UIApplication.shared.delegate as! AppDelegate
        delegate.syncEngine = SyncEngine(objects: [
            SyncObject(type: AccountObject.self)
        ])
        delegate.syncEngine?.pull()
    }
    
    func disableCloud() {
        isEnableCloudSync = false
        cloudSyncAvailable = false
    }
    
    
    func tryBiometricAuth() {
        self.core = nil
        guard !isFirstRun, !isUnlocking, !isLegacyVault else { return }
        
        Task { @MainActor in
            do {
                let core = try await Core2FA_ViewModel.unlockWithBiometrics()
                self.core = core
                self.pushMainView()
            } catch VaultUnlockError.keyNotSaved {
                self.errorDiscription = .init(error: .keyNotSaved)
            } catch VaultUnlockError.needsPassword {
                self.isLegacyVault = true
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
    
    private func pushMainView() {
        withAnimation {
             self.isUnlocked = true
        }
    }
    
    private func getSavedFromCloud() async {
        let header = try? await CloudKitService.fetchVaultHeader()
        let legacy = try? await CloudKitService.fetchPublicEncryptData()
        guard header != nil || legacy?.isEmpty == false else { return }
        await MainActor.run {
            cloudHeader = header
            publicEncryptData = legacy?.first
            showCloudLoadedAlert = true
        }
    }

    private func loadCloudSyncAvailable() async {
        let result = try? await CloudKitService.checkAccountStatus()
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
