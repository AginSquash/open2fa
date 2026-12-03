import XCTest
import CryptoSwift
@testable import open2fa

@MainActor
final class CryptoServiceTests: AppTestCase {
    func testRandomBytes() throws {
        let first = try CryptoService.randomBytes(16)
        let second = try CryptoService.randomBytes(16)
        XCTAssertEqual(first.count, 16)
        XCTAssertNotEqual(first, second)
    }

    func testConstantTimeEqual() {
        XCTAssertTrue(CryptoService.constantTimeEqual(Data([1, 2]), Data([1, 2])))
        XCTAssertFalse(CryptoService.constantTimeEqual(Data([1, 2]), Data([1, 3])))
        XCTAssertFalse(CryptoService.constantTimeEqual(Data([1]), Data([1, 2])))
        XCTAssertFalse(CryptoService.constantTimeEqual(Data(), Data()))
    }

    func testDeriveKey() async throws {
        let salt = Data(repeating: 3, count: 16)
        let first = try await CryptoService.deriveKey(password: "password", salt: salt, iterations: 1000)
        let second = try await CryptoService.deriveKey(password: "password", salt: salt, iterations: 1000)
        XCTAssertEqual(first, second)
        let otherSalt = try await CryptoService.deriveKey(password: "password", salt: Data(repeating: 4, count: 16), iterations: 1000)
        let otherPassword = try await CryptoService.deriveKey(password: "other-password", salt: salt, iterations: 1000)
        XCTAssertNotEqual(first, otherSalt)
        XCTAssertNotEqual(first, otherPassword)
        await expectDerivationFailed(password: "password", salt: salt, iterations: Int.max)
        await expectDerivationFailed(password: "", salt: salt, iterations: 1000)
        await expectDerivationFailed(password: "password", salt: Data(), iterations: 1000)
        await expectDerivationFailed(password: "password", salt: salt, iterations: 0)
    }

    func testEncryptDecrypt() throws {
        let key = Data(repeating: 0x44, count: 32)
        let crypto = CryptoService(key: key)
        let plain = Data("hello vault".utf8)
        let aad = Data("aad".utf8)
        let sealed = try crypto.encrypt(plaintext: plain, aad: aad)
        XCTAssertEqual(crypto.decrypt(iv: sealed.iv, payload: sealed.ciphertext, cipherVersion: KDFParams.current.cipherVersion, aad: aad), plain)
        let open = try crypto.encrypt(plaintext: plain)
        XCTAssertEqual(crypto.decrypt(iv: open.iv, payload: open.ciphertext, cipherVersion: KDFParams.current.cipherVersion), plain)
        XCTAssertNil(crypto.decrypt(iv: sealed.iv, payload: sealed.ciphertext, cipherVersion: KDFParams.current.cipherVersion, aad: Data("no".utf8)))
        XCTAssertNil(CryptoService(key: Data(repeating: 0x55, count: 32)).decrypt(iv: sealed.iv, payload: sealed.ciphertext, cipherVersion: 2, aad: aad))
        var broken = sealed.ciphertext
        broken[broken.count - 1] ^= 0xff
        XCTAssertNil(crypto.decrypt(iv: sealed.iv, payload: broken, cipherVersion: 2, aad: aad))
        XCTAssertNil(crypto.decrypt(iv: Data(repeating: 1, count: 11), payload: sealed.ciphertext, cipherVersion: 2, aad: aad))
        XCTAssertNil(crypto.decrypt(iv: sealed.iv, payload: Data(repeating: 1, count: 16), cipherVersion: 2))
    }

    func testLegacyCipherUsesLegacyKey() throws {
        let main = Data(repeating: 0x11, count: 32)
        let legacy = Data(repeating: 0x22, count: 32)
        let iv = [UInt8](repeating: 0x33, count: 16)
        let plain = Data("v1".utf8)
        let aes = try AES(key: [UInt8](legacy), blockMode: GCM(iv: iv, mode: .combined), padding: .noPadding)
        let payload = Data(try aes.encrypt([UInt8](plain)))
        let withLegacy = CryptoService(key: main, legacyKey: legacy)
        XCTAssertEqual(withLegacy.decrypt(iv: Data(iv), payload: payload, cipherVersion: 1), plain)
        // The DEK is never tried on the CryptoSwift v1 path.
        XCTAssertNil(CryptoService(key: legacy).decrypt(iv: Data(iv), payload: payload, cipherVersion: 1))
        XCTAssertEqual(CryptoService(legacyKey: legacy).decrypt(iv: Data(iv), payload: payload, cipherVersion: 1), plain)
        XCTAssertThrowsError(try CryptoService(legacyKey: legacy).encrypt(plaintext: plain))
        XCTAssertNil(CryptoService(key: main).decrypt(iv: Data(iv), payload: payload, cipherVersion: 1))
    }

    func testWipeClearsTheKey() throws {
        let crypto = CryptoService(key: Data(repeating: 0x66, count: 32))
        let sealed = try crypto.encrypt(plaintext: Data("x".utf8))
        crypto.wipe()
        XCTAssertNil(crypto.decrypt(iv: sealed.iv, payload: sealed.ciphertext, cipherVersion: 2))
    }

    func testStaticSeal() throws {
        let key = Data(repeating: 0x77, count: 32)
        let aad = Data("wrap".utf8)
        let combined = try CryptoService.seal(Data("dek".utf8), key: key, aad: aad)
        XCTAssertEqual(CryptoService.open(combined, key: key, aad: aad), Data("dek".utf8))
        XCTAssertNil(CryptoService.open(combined, key: key, aad: Data("other".utf8)))
        XCTAssertNil(CryptoService.open(Data([1, 2, 3]), key: key, aad: aad))
    }

    func testOpenKVC() throws {
        let key = Data(repeating: 0x88, count: 32)
        let account = try JSONEncoder().encode(AccountData(name: "k", issuer: "k", secret: Data([1])))
        let iv = [UInt8](repeating: 0x19, count: 16)
        let aes = try AES(key: [UInt8](key), blockMode: GCM(iv: iv, mode: .combined), padding: .noPadding)
        let kvc = Data(try aes.encrypt([UInt8](account)))
        XCTAssertTrue(CryptoService(legacyKey: key).openKVC(iv: iv, kvc: kvc))
        XCTAssertFalse(CryptoService(key: key).openKVC(iv: iv, kvc: kvc))
        XCTAssertFalse(CryptoService(legacyKey: Data(repeating: 0x99, count: 32)).openKVC(iv: iv, kvc: kvc))
    }

    func testSaltData() {
        XCTAssertEqual(CryptoService.saltData(stored: Data("salt".utf8).base64EncodedString(), isBase64: true), Data("salt".utf8))
        XCTAssertEqual(CryptoService.saltData(stored: "plain", isBase64: false), Data("plain".utf8))
        XCTAssertNil(CryptoService.saltData(stored: "", isBase64: false))
        XCTAssertNil(CryptoService.saltData(stored: "!!!", isBase64: true))
    }

    private func expectDerivationFailed(password: String, salt: Data, iterations: Int) async {
        do {
            _ = try await CryptoService.deriveKey(password: password, salt: salt, iterations: iterations)
            XCTFail("expected derivationFailed")
        } catch CryptoError.derivationFailed {} catch { XCTFail("\(error)") }
    }
}
