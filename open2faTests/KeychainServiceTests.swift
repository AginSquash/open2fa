import XCTest
import LocalAuthentication
@testable import open2fa

@MainActor
final class KeychainServiceTests: AppTestCase {
    func testKeyRoundTrip() throws {
        let key = Data(repeating: 0xAB, count: 32)
        try env.keychain.setKey(key)
        XCTAssertEqual(env.keychain.getKey(context: LAContext()), key)
        XCTAssertTrue(UserDefaultsService.get(key: .biometricKeyStored))
        env.keychain.removeKey()
        XCTAssertNil(env.keychain.getKey(context: LAContext()))
        XCTAssertFalse(UserDefaultsService.get(key: .biometricKeyStored))
    }

    func testV1Material() {
        env.keychain.setSalt(salt: "salt")
        env.keychain.setIV_KVC(iv: [1, 2, 3])
        env.keychain.setKVC(kvc: Data([4]))
        XCTAssertEqual(env.keychain.getSalt(), "salt")
        XCTAssertEqual(env.keychain.getIV_KVC(), [1, 2, 3])
        XCTAssertEqual(env.keychain.getKVC(), Data([4]))
        XCTAssertTrue(env.keychain.hasV1Vault)
        env.keychain.setKVC(kvc: Data())
        // empty data is still stored; hasV1Vault is presence of the KVC item
        env.keychain.removeV1Items()
        XCTAssertFalse(env.keychain.hasV1Vault)
    }

    func testLoadParams() {
        XCTAssertEqual(env.keychain.loadParams(), .legacy)
        env.keychain.saveParams(KDFParams(version: 9, iterations: 1, cipherVersion: 9, saltIsBase64: true))
        XCTAssertEqual(env.keychain.loadParams(), .legacy)
        env.keychain.saveParams(.legacy)
        XCTAssertEqual(env.keychain.loadParams(), .legacy)
    }

    func testApplyAndReset() throws {
        let data = PublicEncryptData(salt: "s", iv_kvc: [7], kvc: Data([8]), params: .legacy)
        env.keychain.apply(data)
        XCTAssertEqual(env.keychain.getSalt(), "s")
        XCTAssertEqual(env.keychain.getIV_KVC(), [7])
        XCTAssertEqual(env.keychain.getKVC(), Data([8]))
        XCTAssertEqual(env.keychain.loadParams(), .legacy)
        try env.keychain.setKey(Data(repeating: 1, count: 32))
        env.keychain.removeV1Items()
        XCTAssertNil(env.keychain.getSalt())
        XCTAssertNil(env.keychain.getKey(context: LAContext()))
        try env.keychain.setKey(Data(repeating: 2, count: 32))
        env.keychain.setKVC(kvc: Data([1]))
        env.keychain.reset()
        XCTAssertNil(env.keychain.getKVC())
        XCTAssertFalse(UserDefaultsService.get(key: .biometricKeyStored))
    }

    func testFailWrites() {
        env.keychain.failWrites = true
        XCTAssertThrowsError(try env.keychain.setKey(Data([1])))
    }
}
