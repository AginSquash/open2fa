//
//  BiometricAuthService.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 04.05.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation
import LocalAuthentication

@MainActor
class BiometricAuthService {
    enum BAError: Error {
        case authError
        case noBiometric
        case keychainNotSet
    }
    
    static func authenticatedContext() async throws -> LAContext {
        guard UserDefaultsService.get(key: .storageLocalKeychainEnable) else { throw BAError.keychainNotSet }
        let context = LAContext()
        // No reuse window: unlocking the device a moment ago must not unlock the vault.
        context.touchIDAuthenticationAllowableReuseDuration = 0
        let reason = NSLocalizedString("Please identify yourself to unlock the app", comment: "Biometric auth")

        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            _debugPrint(error?.localizedDescription ?? "Can't evaluate policy")
            throw BAError.noBiometric
        }

        let isAuthenticated = try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
        guard isAuthenticated else { throw BAError.authError }
        return context
    }

    static func tryBiometricAuth() async throws -> Bool {
        _ = try await authenticatedContext()
        return true
    }
}

@MainActor
protocol BiometricAuthenticating: AnyObject {
    var biometryType: LABiometryType { get }
    func authenticatedContext() async throws -> LAContext
}

@MainActor
final class LiveBiometrics: BiometricAuthenticating {
    var biometryType: LABiometryType {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return context.biometryType
    }

    func authenticatedContext() async throws -> LAContext {
        try await BiometricAuthService.authenticatedContext()
    }
}

#if DEBUG
@MainActor
final class StubBiometrics: BiometricAuthenticating {
    var biometryType: LABiometryType = .faceID
    var result: Result<Void, Error> = .success(())
    private(set) var calls = 0

    func authenticatedContext() async throws -> LAContext {
        calls += 1
        try result.get()
        return LAContext()
    }
}
#endif
