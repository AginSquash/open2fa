//
//  PreferencesViewModel.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 03.05.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation
import SwiftUI
@MainActor
class PreferencesViewModel: ObservableObject {
    @Published var isEnableLocalKeychain: Bool = false
    @Published var showKeychainText: Bool = false
    @Published var isEnableCloudSync: Bool = false

    @Published var isCloudAlreadyUsed: Bool = false
    @Published var cloudSyncAvailable: Bool = true
    /// Choice shown when turning sync on and iCloud already has a vault.
    @Published var showCloudChoiceAlert: Bool = false
    /// Same DEK as this device. A different vault can only be replaced, never merged.
    @Published var cloudMergeAllowed: Bool = false
    @Published var showDeleteCloudConfirm: Bool = false
    @Published var cloudErrorMessage: String?

    var isRollbackCloud: Bool = false
    private var isRollbackKeychain = false
    private var pendingRemoteHeader: VaultHeader?
    
    
    init() {
        isEnableLocalKeychain = UserDefaultsService.get(key: .storageLocalKeychainEnable)
        isEnableCloudSync = UserDefaultsService.get(key: .cloudSync)
        
        Task { await loadCloudSyncAvailable() }
        Task { await getSavedFromCloud() }
    }
    
    func onChangeLocalKeychain(_ value: Bool, core: Core2FA_ViewModel) {
        guard !isRollbackKeychain else {
            isRollbackKeychain = false
            return
        }
        if value {
            do {
                try core.enrollBiometricKey()
                UserDefaultsService.set(true, forKey: .storageLocalKeychainEnable)
                showKeychainText = false
            } catch {
                isRollbackKeychain = true
                isEnableLocalKeychain = false
                showKeychainText = true
            }
        } else {
            KeychainService.shared.removeKey()
            UserDefaultsService.set(false, forKey: .storageLocalKeychainEnable)
            showKeychainText = false
        }
    }
    
    func toggleBackCloud() {
        self.isRollbackCloud = true
        self.isEnableCloudSync.toggle()
    }
    
    func onChangeCloudSync(_ value: Bool, core: Core2FA_ViewModel) {
        guard !self.isRollbackCloud else { self.isRollbackCloud = false; return }
        if value {
            if isCloudAlreadyUsed {
                Task { await prepareCloudChoice(core: core) }
            } else {
                enableCloud()
            }
        } else {
            stopCloudSync()
        }
    }

    /// Stops sync on this device. Records and the vault header stay in iCloud.
    func stopCloudSync() {
        SyncCoordinator.shared.stop()
        UserDefaultsService.set(false, forKey: .cloudSync)
    }

    func mergeWithCloud(core: Core2FA_ViewModel) {
        guard cloudMergeAllowed, let remote = pendingRemoteHeader else {
            cloudErrorMessage = NSLocalizedString("This iCloud vault belongs to a different password. It cannot be merged.", comment: "")
            toggleBackCloud()
            return
        }
        Task {
            do {
                UserDefaultsService.set(true, forKey: .cloudSync)
                if remote.revision > core.localHeaderRevision {
                    await core.adoptNewerCloudHeader()
                } else {
                    try await core.pushLocalHeaderIfNewer(than: remote.revision)
                }
                SyncCoordinator.shared.start(pull: true)
                isCloudAlreadyUsed = true
            } catch {
                UserDefaultsService.set(false, forKey: .cloudSync)
                SyncCoordinator.shared.stop()
                cloudErrorMessage = cloudErrorText(error)
                toggleBackCloud()
            }
        }
    }

    func replaceCloudAndEnable() {
        Task {
            do {
                try await SyncCoordinator.shared.deleteRemoteData()
                enableCloud()
            } catch {
                cloudErrorMessage = cloudErrorText(error)
                toggleBackCloud()
            }
        }
    }

    /// Explicit wipe. Data disappears on every device signed into this iCloud account.
    func deleteRemoteData() {
        Task {
            do {
                try await SyncCoordinator.shared.deleteRemoteData()
                UserDefaultsService.set(false, forKey: .cloudSync)
                isEnableCloudSync = false
                isCloudAlreadyUsed = false
                pendingRemoteHeader = nil
            } catch {
                cloudErrorMessage = cloudErrorText(error)
            }
        }
    }

    private func prepareCloudChoice(core: Core2FA_ViewModel) async {
        do {
            let header = try await CloudKitService.fetchVaultHeader()
            pendingRemoteHeader = header
            if let header {
                cloudMergeAllowed = core.vaultHeaderMatches(header)
            } else {
                cloudMergeAllowed = false
            }
            showCloudChoiceAlert = true
        } catch {
            cloudErrorMessage = cloudErrorText(error)
            toggleBackCloud()
        }
    }

    private func enableCloud() {
        UserDefaultsService.set(true, forKey: .cloudSync)
        SyncCoordinator.shared.start(pull: false)
        if case .v2(let header) = VaultService.state() {
            Task {
                do {
                    _ = try await CloudKitService.claimVaultHeader(header)
                    isCloudAlreadyUsed = true
                } catch {
                    cloudErrorMessage = cloudErrorText(error)
                }
            }
        } else {
            isCloudAlreadyUsed = true
        }
    }

    private func cloudErrorText(_ error: Error) -> String {
        if let vault = error as? VaultUnlockError {
            return vault.userFacingMessage
        }
        return NSLocalizedString("Could not update iCloud. Sync was not changed.", comment: "")
    }
    
    private func getSavedFromCloud() async {
        let header = try? await CloudKitService.fetchVaultHeader()
        let legacy = try? await CloudKitService.fetchPublicEncryptData()
        guard header != nil || legacy != nil else { return }
        await MainActor.run {
            isCloudAlreadyUsed = header != nil || legacy?.isEmpty == false
        }
    }
    
    private func loadCloudSyncAvailable() async {
        let result = try? await CloudKitService.checkAccountStatus()
        guard let result = result else { return }
        await MainActor.run {
            cloudSyncAvailable = (result == .available)
        }
    }
}
