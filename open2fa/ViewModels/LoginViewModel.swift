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
    /// The vault was upgraded on another device and its password was changed there.
    @Published private(set) var needsChangedPassword = false
    @Published private(set) var needsRecovery = false
    @Published private(set) var lockedAccountCount: Int = 0
    
    /// The owner. Unlocking moves `app.phase` to `.unlocked`.
    private let app: AppModel
    
    @Published var publicEncryptData: PublicEncryptData? = nil
    private var cloudRequest = UUID()
    private var candidate: CloudVaultPreview?
    @Published var isLoadedFromCloud: Bool = false
    @Published var isFirstRun = false
    
    var isDisableLoginButton: Bool {
        if needsRecovery || enteredPassword.isEmpty || isUnlocking { return true }
        if isFirstRun {
            if !VaultCryptography.passwordsMatch(enteredPassword, enteredPasswordSecond) { return true }
            if PasswordPolicy.rejectionReason(enteredPassword) != nil { return true }
        }
        return false
    }
    
    var availableBiometricAuth: String
    var availableBiometricAuthImg: String
    
    init(app: AppModel) {
        self.app = app
        let biometricType = LAContext.BiometricType(biometryType: app.dependencies.biometrics.biometryType)
        availableBiometricAuth = biometricType.rawValue
        availableBiometricAuthImg = biometricType.rawValue.lowercased()

        readStartupState()
    }

    func retryStartup() {
        app.retryStartup()
        readStartupState()
    }

    private func readStartupState() {
        needsRecovery = false
        isFirstRun = false
        isLegacyVault = false
        needsChangedPassword = false
        errorDiscription = nil
        switch app.dependencies.vault.state() {
        case .needsRecovery:
            self.needsRecovery = true
        case .keychainUnavailable(let error):
            needsRecovery = true
            self.errorDiscription = .init(error: .vault, message: error.localizedDescription)
        case .uninitialized:
            self.isFirstRun = true
        case .v1:
            self.isLegacyVault = true
        case .v2: break
        }
        
        if isFirstRun {
            lockedAccountCount = 0
            let request = cloudRequest
            Task { await getSavedFromCloud(request: request) }
        } else {
            self.isEnablelocalKeychain = app.dependencies.preferences.get(key: .storageLocalKeychainEnable)
            self.lockedAccountCount = app.lockedAccountCount()
        }
    }
    
    /// Requires the user's explicit choice after a failed shared upgrade.
    func upgradeWithoutCloud() {
        guard isLegacyVault, !isLoadedFromCloud else { return }
        loginButtonAction(withoutCloud: true)
    }

    func enterChangedPassword() {
        enteredPassword = ""
        needsChangedPassword = true
    }

    func loginButtonAction(withoutCloud: Bool = false) {
        guard !isUnlocking else { return }
        isUnlocking = true
        let password = enteredPassword
        let saveKey = isEnablelocalKeychain && !availableBiometricAuth.isEmpty
        let firstRun = isFirstRun
        let enableCloud = isEnableCloudSync
        let attempt = app.beginUnlock()
        Task {
            defer { isUnlocking = false }
            do {
                if isLoadedFromCloud, let candidate {
                    try await restore(candidate, password: password, saveKey: saveKey, attempt: attempt)
                } else {
                    try await app.unlock(password: password, saveKey: saveKey, enforcePolicy: firstRun,
                                         withoutCloud: withoutCloud, attempt: attempt)
                }
                app.dependencies.preferences.set(true, forKey: .alreadyInited)
                self.isLegacyVault = false
                self.enteredPassword = ""
                self.enteredPasswordSecond = ""
                if firstRun && enableCloud {
                    do {
                        try await app.connectCloud(password: password)
                    } catch {
                        app.cloudConnectionMessage = CloudVaultPreview.message(for: error)
                    }
                }
            } catch AccountEditorError.locked {
                enteredPassword = ""
                enteredPasswordSecond = ""
                if case .v2 = app.dependencies.vault.state() {
                    isFirstRun = false
                    isLoadedFromCloud = false
                    isLegacyVault = false
                    lockedAccountCount = app.lockedAccountCount()
                }
            } catch let error as KeychainOperationError {
                // A password vault may already have committed before saving its biometric key failed.
                if case .v2 = app.dependencies.vault.state() {
                    isFirstRun = false
                    isLoadedFromCloud = false
                    isEnablelocalKeychain = false
                }
                errorDiscription = .init(error: .vault, message: error.localizedDescription)
            } catch let error as VaultUnlockError {
                self.present(error)
            } catch {
                self.errorDiscription = .init(error: .cannotCreateCore2FA)
            }
        }
    }
    
    func deleteCloudData() {
        guard !isUnlocking, canRestoreIntoEmptyVault(), let candidate else { return }
        isUnlocking = true
        Task {
            defer { isUnlocking = false }
            do {
                try await app.dependencies.sync.replacement.begin(preview: candidate, session: nil)
                self.candidate = nil
                self.publicEncryptData = nil
                showCloudLoadedAlert = false
            } catch {
                errorDiscription = .init(error: .vault, message: CloudVaultPreview.message(for: error))
                showCloudLoadedAlert = true
            }
        }
    }

    func restoreCloudData() {
        guard !isUnlocking, canRestoreIntoEmptyVault(), let candidate else { return }
        guard !candidate.orphanedAccounts else {
            errorDiscription = .init(error: .vault, message: CloudVaultPreview.message(for: VaultUnlockError.needsRecovery))
            showCloudLoadedAlert = true
            return
        }
        isLegacyVault = candidate.header == nil
        isEnableCloudSync = true
        isFirstRun = false
        isLoadedFromCloud = true
        showCloudLoadedAlert = false
    }

    private func restore(_ preview: CloudVaultPreview, password: String, saveKey: Bool, attempt: AppModel.UnlockAttempt) async throws {
        try app.checkUnlock(attempt)
        if let header = preview.header {
            guard canRestoreIntoEmptyVault() else { throw VaultUnlockError.needsRecovery }
            try await preview.checkCurrent(in: app.dependencies.cloud)
            try app.checkUnlock(attempt)
            let session = try await app.dependencies.connection.restore(expected: header, password: password, account: preview.account)
            try app.checkUnlock(attempt)
            let opened = app.dependencies.vault.configureQuickUnlock(for: session, requested: saveKey)
            app.dependencies.preferences.set(true, forKey: .cloudSync)
            try await app.finishUnlock(session, attempt: attempt)
            app.vaultNotice = opened.quickUnlock.warning
            await app.dependencies.sync.startVerified(pull: true)
            return
        }

        try await preview.checkCurrent(in: app.dependencies.cloud)
        // A legacy KVC is installed only after this password proves ownership.
        var verified: PublicEncryptData?
        for legacy in preview.legacy where legacy.kdfParams == .legacy {
            guard let salt = CryptoService.saltData(stored: legacy.salt, isBase64: legacy.saltIsBase64) else { continue }
            let key = try await CryptoService.deriveKey(password: password, salt: salt, iterations: legacy.kdfIterations)
            let crypto = CryptoService(legacyKey: key)
            let matches = legacy.canRecover(with: crypto)
            let sameVault = matches && preview.legacy.allSatisfy { $0.canRecover(with: crypto) }
            crypto.wipe()
            if matches && !sameVault { throw VaultUnlockError.headerConflict }
            if matches { verified = legacy; break }
        }
        guard let verified else { throw VaultUnlockError.wrongPassword }
        try await preview.checkCurrent(in: app.dependencies.cloud)
        try app.checkUnlock(attempt)
        let vault = app.dependencies.vault
        switch vault.state() {
        case .uninitialized:
            try app.dependencies.keychain.apply(verified)
        case .v1 where try app.dependencies.keychain.getKVC() == verified.kvc:
            break
        default:
            throw VaultUnlockError.needsRecovery
        }
        let opened = try await vault.openWithPassword(password: password, saveKey: saveKey, enforcePolicy: false,
                                                      restoringLegacyAccount: preview.account)
        try await app.finishUnlock(opened.session, attempt: attempt)
        app.vaultNotice = opened.quickUnlock.warning
        do {
            try await app.connectCloud(password: password, account: preview.account)
        } catch {
            app.cloudConnectionMessage = CloudVaultPreview.message(for: error)
        }
    }

    private func canRestoreIntoEmptyVault() -> Bool {
        guard case .uninitialized = app.dependencies.vault.state() else {
            showCloudLoadedAlert = false
            present(.needsRecovery)
            return false
        }
        return true
    }

    private func present(_ error: VaultUnlockError) {
        if case .needsRecovery = app.dependencies.vault.state() {
            needsRecovery = true
            isFirstRun = false
        } else if case .headerConflict = error, isLoadedFromCloud {
            // The checked copy ceased to be current. Retrying the password
            // against that same preview would always fail its identity check.
            enteredPassword = ""
            errorDiscription = .init(error: .cloudRestoreChanged)
            return
        }
        errorDiscription = .from(error)
    }

    func disableCloud() {
        guard !isUnlocking else { return }
        isEnableCloudSync = false
        cloudSyncAvailable = false
        showCloudLoadedAlert = false
    }
    
    
    func tryBiometricAuth() {
        guard !needsRecovery, !isFirstRun, !isLoadedFromCloud, !isUnlocking, !isLegacyVault,
              isEnablelocalKeychain, app.dependencies.preferences.get(key: .storageLocalKeychainEnable),
              !availableBiometricAuth.isEmpty else { return }

        isUnlocking = true
        let attempt = app.beginUnlock()
        Task { @MainActor in
            defer { isUnlocking = false }
            do {
                try await app.unlockWithBiometrics(attempt: attempt)
            } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
                return
            } catch VaultUnlockError.wrongPassword {
                // A failed DEK check removed an invalid stored key. No password was entered.
                self.errorDiscription = .init(error: .keyNotSaved)
            } catch let error as KeychainOperationError {
                self.errorDiscription = .init(error: .vault, message: error.localizedDescription)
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
            isEnablelocalKeychain = app.dependencies.preferences.get(key: .storageLocalKeychainEnable)
            lockedAccountCount = app.lockedAccountCount()
        }
    }

    enum ManualRestore: Equatable {
        case found, empty, signedOut, offline, damaged, changed
        var message: String? {
            switch self {
            case .found: return nil
            case .empty: return L10n.Cloud.noVault
            case .signedOut: return L10n.Cloud.signedOut
            case .offline: return VaultUnlockError.cloudUnavailable.userFacingMessage
            case .damaged: return CloudVaultPreview.message(for: VaultUnlockError.needsRecovery)
            case .changed: return CloudVaultPreview.message(for: VaultUnlockError.headerConflict)
            }
        }
    }

    func checkCloudForManualRestore() async -> ManualRestore {
        let request = UUID()
        cloudRequest = request
        candidate = nil
        showCloudLoadedAlert = false
        do {
            let status = try await app.dependencies.cloud.checkAccountStatus()
            if status == .noAccount { return .signedOut }
            guard status == .available else { return .offline }
            let found = try await CloudVaultPreview.read(from: app.dependencies.cloud)
            guard request == cloudRequest, !isUnlocking, case .uninitialized = app.dependencies.vault.state() else { return .changed }
            guard !found.orphanedAccounts else { return .damaged }
            guard found.hasVault else { return .empty }
            cloudSyncAvailable = true
            candidate = found
            publicEncryptData = found.legacy.first
            restoreCloudData()
            return .found
        } catch VaultUnlockError.needsRecovery { return .damaged }
        catch VaultUnlockError.headerConflict { return .changed }
        catch { return .offline }
    }

    func cancelCloudRestore() {
        guard !isUnlocking, case .uninitialized = app.dependencies.vault.state() else { return }
        enteredPassword = ""
        enteredPasswordSecond = ""
        candidate = nil
        publicEncryptData = nil
        isLoadedFromCloud = false
        isLegacyVault = false
        isFirstRun = true
        isEnableCloudSync = false
    }

    private func getSavedFromCloud(request: UUID) async {
        guard request == cloudRequest else { return }
        do {
            if try app.dependencies.storage.cloudReplacement() != nil {
                try await app.dependencies.sync.replacement.resume(session: nil)
            }
            let preview = try await CloudVaultPreview.read(from: app.dependencies.cloud)
            guard request == cloudRequest, !isUnlocking, isFirstRun, case .uninitialized = app.dependencies.vault.state() else { return }
            cloudSyncAvailable = true
            guard preview.hasVault else { return }
            candidate = preview
            publicEncryptData = preview.legacy.first
            showCloudLoadedAlert = true
        } catch {
            guard request == cloudRequest, isFirstRun, !isUnlocking else { return }
            disableCloud()
            if case VaultUnlockError.needsRecovery = error {
                errorDiscription = .init(error: .vault, message: CloudVaultPreview.message(for: error))
            }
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
            case cloudRestoreChanged
            case cloudUpgrade
            case cloudPasswordChanged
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
                return errorType(error: .needsRecovery, message: error.userFacingMessage)
            case .weakPassword:
                return errorType(error: .weakPassword, message: error.userFacingMessage)
            case .keyNotSaved:
                return errorType(error: .keyNotSaved)
            case .cryptoFailure:
                return errorType(error: .cannotCreateCore2FA)
            case .needsPassword, .cloudUnavailable, .headerConflict, .passwordChangePending:
                return errorType(error: .vault, message: error.userFacingMessage)
            case .cloudUpgrade(let problem):
                return errorType(error: problem == .passwordChanged ? .cloudPasswordChanged : .cloudUpgrade,
                                 message: error.userFacingMessage)
            }
        }
    }
}


// Retain the identity and metadata shown by a destructive or restore confirmation.
struct CloudVaultPreview: Codable, Equatable, Sendable {
    let account: String
    let header: VaultHeader?
    let legacy: [PublicEncryptData]

    var orphanedAccounts: Bool = false
    var hasVault: Bool { header != nil || !legacy.isEmpty || orphanedAccounts }

    static func read(from cloud: any CloudGateway) async throws -> Self {
        let account = try await cloud.accountIdentifier()
        let header = try await cloud.fetchVaultHeader()
        if let header {
            guard header.isSupported, header.formatVersion == VaultHeader.currentFormat,
                  header.minReaderVersion > 0, header.revision > 0 else { throw VaultUnlockError.needsRecovery }
        }
        let legacy = header == nil ? try await cloud.fetchPublicEncryptData() : []
        guard try await cloud.accountIdentifier() == account else { throw VaultUnlockError.headerConflict }
        let orphans = if header == nil && legacy.isEmpty { try await cloud.hasCloudAccounts() } else { false }
        guard try await cloud.accountIdentifier() == account else { throw VaultUnlockError.headerConflict }
        return Self(account: account, header: header, legacy: legacy, orphanedAccounts: orphans)
    }

    func checkCurrent(in cloud: any CloudGateway) async throws {
        let fresh = try await Self.read(from: cloud)
        guard fresh.account == account, fresh.header == header, Set(fresh.legacy) == Set(legacy), fresh.orphanedAccounts == orphanedAccounts else {
            throw VaultUnlockError.headerConflict
        }
    }

    static func message(for error: Error) -> String {
        if case VaultUnlockError.needsRecovery = error {
            return L10n.Cloud.unreadableHeader
        }
        if case VaultUnlockError.headerConflict = error {
            return L10n.Cloud.vaultChanged
        }
        return (error as? VaultUnlockError)?.userFacingMessage ?? VaultUnlockError.cloudUnavailable.userFacingMessage
    }
}
