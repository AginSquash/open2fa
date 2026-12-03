import XCTest
import LocalAuthentication
@testable import open2fa

@MainActor
final class KeychainServiceTests: AppTestCase {
    func testKeyRoundTrip() throws {
        let key = Data(repeating: 0xAB, count: 32)
        try env.keychain.setKey(key)
        XCTAssertEqual(try env.keychain.getKey(context: LAContext()), key)
        XCTAssertTrue(UserDefaultsService.get(key: .biometricKeyStored))
        try env.keychain.removeKey()
        XCTAssertNil(try env.keychain.getKey(context: LAContext()))
        XCTAssertFalse(UserDefaultsService.get(key: .biometricKeyStored))
    }

    func testV1Material() throws {
        try env.keychain.setSalt(salt: "salt")
        try env.keychain.setIV_KVC(iv: [1, 2, 3])
        try env.keychain.setKVC(kvc: Data([4]))
        XCTAssertEqual(try env.keychain.getSalt(), "salt")
        XCTAssertEqual(try env.keychain.getIV_KVC(), [1, 2, 3])
        XCTAssertEqual(try env.keychain.getKVC(), Data([4]))
        XCTAssertTrue(try env.keychain.hasV1Vault)
        try env.keychain.setKVC(kvc: Data())
        // empty data is still stored; hasV1Vault is presence of the KVC item
        try env.keychain.removeV1Items()
        XCTAssertFalse(try env.keychain.hasV1Vault)
    }

    func testLoadParams() throws {
        XCTAssertEqual(try env.keychain.loadParams(), .legacy)
        try env.keychain.saveParams(KDFParams(version: 9, iterations: 1, cipherVersion: 9, saltIsBase64: true))
        XCTAssertThrowsError(try env.keychain.loadParams())
        try env.keychain.saveParams(.legacy)
        XCTAssertEqual(try env.keychain.loadParams(), .legacy)
    }

    func testApplyAndReset() throws {
        let data = PublicEncryptData(salt: "s", iv_kvc: [7], kvc: Data([8]), params: .legacy)
        try env.keychain.apply(data)
        XCTAssertEqual(try env.keychain.getSalt(), "s")
        XCTAssertEqual(try env.keychain.getIV_KVC(), [7])
        XCTAssertEqual(try env.keychain.getKVC(), Data([8]))
        XCTAssertEqual(try env.keychain.loadParams(), .legacy)
        try env.keychain.setKey(Data(repeating: 1, count: 32))
        try env.keychain.removeV1Items()
        XCTAssertNil(try env.keychain.getSalt())
        XCTAssertEqual(try env.keychain.getKey(context: LAContext()), Data(repeating: 1, count: 32))
        try env.keychain.setKey(Data(repeating: 2, count: 32))
        try env.keychain.setKVC(kvc: Data([1]))
        try env.keychain.reset()
        XCTAssertNil(try env.keychain.getKVC())
        XCTAssertFalse(UserDefaultsService.get(key: .biometricKeyStored))
    }

    func testReadErrorsDoNotCreateANewVaultAndFailedRemovalPreservesFlag() async throws {
        XCTAssertNil(try env.keychain.getKVC())
        env.keychain.failReads = true
        do {
            _ = try await env.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
            XCTFail("failed read treated as absence")
        } catch KeychainOperationError.read {}
        XCTAssertNil(try env.storage.vaultHeader())
        XCTAssertThrowsError(try env.keychain.getKey(context: LAContext()))
        env.keychain.failReads = false
        let key = Data(repeating: 9, count: 32)
        try env.keychain.setKey(key)
        env.keychain.failRemovals = true
        XCTAssertThrowsError(try env.keychain.removeKey())
        XCTAssertTrue(UserDefaultsService.get(key: .biometricKeyStored))
        XCTAssertEqual(try env.keychain.getKey(context: LAContext()), key)
    }

    func testBiometricStoreUsesCurrentEnrollmentAndDeviceOnlyAccess() {
        let config = KeychainService.biometricStore()
        XCTAssertTrue(config.authenticationPolicy?.contains(.biometryCurrentSet) == true)
        XCTAssertEqual(config.accessibility, .whenUnlockedThisDeviceOnly)
        XCTAssertFalse(config.synchronizable)
    }

    func testFailWrites() {
        env.keychain.failWrites = true
        XCTAssertThrowsError(try env.keychain.setKey(Data([1])))
    }
}
