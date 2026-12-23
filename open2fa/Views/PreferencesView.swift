//
//  PreferencesView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 17.06.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI

struct PreferencesView: View {
    var body: some View {
        SettingsView()
    }
}

extension VaultUnlockError {
    var userFacingMessage: String {
        switch self {
        case .wrongPassword:
            return L10n.Password.incorrect
        case .weakPassword(let reason):
            return reason.message
        case .needsRecovery:
            return L10n.Vault.missingCheck
        case .incompleteVault:
            return L10n.Vault.decryptionFailed
        case .keyNotSaved:
            return L10n.Unlock.enableAgain
        case .cryptoFailure:
            return L10n.Common.unexpectedError
        case .needsPassword:
            return L10n.Vault.upgradePrompt
        case .cloudUnavailable:
            return L10n.Cloud.unreachable
        case .passwordChangePending:
            return L10n.Vault.pendingPasswordChange
        case .headerConflict:
            return L10n.Cloud.passwordConflict
        case .cloudUpgrade(let problem):
            let reason = switch problem {
            case .unavailable: L10n.Cloud.upgradeUnavailable
            case .passwordChanged: L10n.Cloud.upgradePasswordChanged
            case .mismatch: L10n.Cloud.upgradeMismatch
            }
            return reason + "\n\n" + L10n.Cloud.upgradeWithoutSync
        }
    }
}

struct PreferencesView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            PreferencesView().environment(AppModel.preview())
        }
    }
}
