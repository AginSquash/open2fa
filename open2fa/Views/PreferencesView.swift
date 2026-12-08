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
        NavigationStack {
            PreferencesView().environment(AppModel.preview())
        }
    }
}
