import Foundation
import KeychainAccess
import LocalAuthentication

enum KeychainOperationError: LocalizedError {
    case read(Error)
    case write(Error)
    case remove(Error)

    var errorDescription: String? {
        switch self {
        case .read(let error): return String(format: String(localized: "Could not read the Keychain. %@"), error.localizedDescription)
        case .write(let error): return String(format: String(localized: "Could not save the key in the Keychain. %@"), error.localizedDescription)
        case .remove(let error): return String(format: String(localized: "Could not remove the key from the Keychain. %@"), error.localizedDescription)
        }
    }
}

@MainActor
final class KeychainService {
    enum KTag: String { case key, salt, iv_kvc, kvc, cryptoParams }

    private let keychainLocal = Keychain(service: "com.vladvrublevsky.open2fa.local")
        .synchronizable(false)
        .accessibility(.whenUnlockedThisDeviceOnly)
    private let keychainBiometric: Keychain
    private var memory: [String: Data]?
    private var biometricMemory: Data?
    #if DEBUG
    var failReads = false
    var failWrites = false
    var failRemovals = false
    #endif

    static func biometricStore() -> Keychain {
        Keychain(service: "com.vladvrublevsky.open2fa.biometric")
            .synchronizable(false)
            .accessibility(.whenUnlockedThisDeviceOnly, authenticationPolicy: .biometryCurrentSet)
    }

    private let preferences: UserDefaultsService

    init(inMemory: Bool = false, preferences: UserDefaultsService? = nil) {
        self.preferences = preferences ?? UserDefaultsService(inMemory ? UserDefaultsService.isolatedSuite() : .standard)
        memory = inMemory ? [:] : nil
        keychainBiometric = Self.biometricStore()
    }

    func getIV_KVC() throws -> [UInt8]? { try readLocal(.iv_kvc).map { Array($0) } }
    func setIV_KVC(iv: [UInt8]) throws { try writeLocal(.iv_kvc, Data(iv)) }
    func getKVC() throws -> Data? { try readLocal(.kvc) }
    func setKVC(kvc: Data) throws { try writeLocal(.kvc, kvc) }
    func setSalt(salt: String) throws { try writeLocal(.salt, Data(salt.utf8)) }

    func getSalt() throws -> String? {
        guard let bytes = try readLocal(.salt) else { return nil }
        guard let salt = String(data: bytes, encoding: .utf8) else { throw VaultUnlockError.needsRecovery }
        return salt
    }

    func loadParams() throws -> KDFParams {
        guard let data = try readLocal(.cryptoParams) else { return .legacy }
        guard let params = try? JSONDecoder().decode(KDFParams.self, from: data), KDFParams.isAllowed(params) else {
            throw VaultUnlockError.needsRecovery
        }
        return params
    }

    func saveParams(_ params: KDFParams) throws {
        try writeLocal(.cryptoParams, JSONEncoder().encode(params))
    }

    func apply(_ data: PublicEncryptData) throws {
        // KVC is the presence marker. Publish it only after the remaining items are on disk.
        try setSalt(salt: data.salt)
        try setIV_KVC(iv: data.iv_kvc)
        try saveParams(data.kdfParams)
        try setKVC(kvc: data.kvc)
    }

    var hasV1Vault: Bool { get throws { try getKVC() != nil } }

    func removeV1Items() throws {
        for tag in [KTag.key, .iv_kvc, .salt, .cryptoParams, .kvc] { try removeLocal(tag) }
    }

    func getKey(context: LAContext) throws -> Data? {
        let key = try readBiometricKey(context: context)
        // A cancelled prompt, an inaccessible device and a temporary read failure all
        // throw. Only a definitive item-not-found result permits automatic re-enrollment.
        if key == nil { preferences.set(false, forKey: .biometricKeyStored) }
        return key
    }

    private func readBiometricKey(context: LAContext) throws -> Data? {
        do {
            if memory != nil {
                #if DEBUG
                if failReads { throw CocoaError(.fileReadNoPermission) }
                #endif
                return biometricMemory
            }
            // KeychainAccess returns nil only for errSecItemNotFound and throws all other OSStatus values.
            return try keychainBiometric.authenticationContext(context).getData(KTag.key.rawValue)
        } catch { throw KeychainOperationError.read(error) }
    }

    func setKey(_ key: Data, context: LAContext? = nil) throws {
        try removeLocal(.key)
        do {
            if memory != nil {
                #if DEBUG
                if failWrites { throw CocoaError(.fileWriteNoPermission) }
                #endif
                biometricMemory = key
            } else {
                let writer = context.map { keychainBiometric.authenticationContext($0) } ?? keychainBiometric
                try writer.set(key, key: KTag.key.rawValue)
            }
        } catch { throw KeychainOperationError.write(error) }
        preferences.set(true, forKey: .biometricKeyStored)
    }

    func removeKey() throws {
        try removeLocal(.key)
        do {
            if memory != nil {
                #if DEBUG
                if failRemovals { throw CocoaError(.fileWriteNoPermission) }
                #endif
                biometricMemory = nil
            } else {
                try keychainBiometric.remove(KTag.key.rawValue)
            }
        } catch { throw KeychainOperationError.remove(error) }
        preferences.set(false, forKey: .biometricKeyStored)
    }

    func reset() throws {
        try removeV1Items()
        try removeKey()
    }

    private func readLocal(_ tag: KTag) throws -> Data? {
        do {
            if let memory {
                #if DEBUG
                if failReads { throw CocoaError(.fileReadNoPermission) }
                #endif
                return memory[tag.rawValue]
            }
            return try keychainLocal.getData(tag.rawValue)
        } catch { throw KeychainOperationError.read(error) }
    }

    private func writeLocal(_ tag: KTag, _ value: Data) throws {
        do {
            if memory != nil {
                #if DEBUG
                if failWrites { throw CocoaError(.fileWriteNoPermission) }
                #endif
                memory?[tag.rawValue] = value
            } else {
                try keychainLocal.set(value, key: tag.rawValue)
            }
        } catch { throw KeychainOperationError.write(error) }
    }

    private func removeLocal(_ tag: KTag) throws {
        do {
            if memory != nil {
                #if DEBUG
                if failRemovals { throw CocoaError(.fileWriteNoPermission) }
                #endif
                memory?[tag.rawValue] = nil
            } else {
                try keychainLocal.remove(tag.rawValue)
            }
        } catch { throw KeychainOperationError.remove(error) }
    }
}
