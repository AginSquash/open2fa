import XCTest
import CryptoSwift
@testable import Open2FACore

final class BackupTests: XCTestCase {
    private let password = "correct horse battery"

    func testFrozenBackups() async throws {
        let v8 = try await BackupReader.accounts(from: fixture("backup_v8.o2fa"), password: password)
        XCTAssertEqual(v8.map(\.id), ["golden-totp"])
        let v7 = try await BackupReader.accounts(from: fixture("backup_v7.o2fa"), password: password)
        XCTAssertEqual(v7.map(\.name), ["golden"])
        let legacy = try await BackupReader.accounts(from: fixture("legacy_codes.o2fa"), password: password)
        XCTAssertEqual(Set(legacy.map(\.name)), ["golden", "counter"])
        XCTAssertEqual(legacy.first { $0.name == "counter" }?.type, .HOTP)
    }

    func testWriterRoundTrip() async throws {
        let account = AccountData(name: "n", issuer: "i", secret: Data([1, 2, 3, 4]))
        let file = try await BackupWriter.seal(accounts: [account], password: password)
        let data = try JSONEncoder().encode(file)
        let opened = try await BackupReader.accounts(from: data, password: password)
        XCTAssertEqual(opened.first?.secret, account.secret)
        do {
            _ = try await BackupReader.accounts(from: data, password: "wrong password!!")
            XCTFail("wrong password must fail")
        } catch BackupReadError.wrongPassword {}
    }

    func testReaderRejectsGarbage() async {
        for sample in [Data("not json".utf8), Data("{}".utf8), Data("[]".utf8)] {
            do {
                _ = try await BackupReader.accounts(from: sample, password: password)
                XCTFail("expected wrongFormat")
            } catch BackupReadError.wrongFormat {} catch { XCTFail("\(error)") }
        }
    }

    func testV8TamperIsWrongPassword() async throws {
        let account = AccountData(name: "n", issuer: "i", secret: Data([1, 2, 3, 4]))
        let file = try await BackupWriter.seal(accounts: [account], password: password)
        let kdf = try XCTUnwrap(file.exportKDF)
        let payload = try XCTUnwrap(file.accounts)
        let badKDF = ExportKDF(iterations: kdf.iterations + 1, salt: kdf.salt)
        let iterations = AccountsFileStruct(exportKDF: badKDF, iv: file.iv, accounts: payload)
        await expectWrongPassword(try JSONEncoder().encode(iterations))

        var bytes = [UInt8](payload)
        bytes[0] ^= 0xff
        let broken = AccountsFileStruct(exportKDF: kdf, iv: file.iv, accounts: Data(bytes))
        await expectWrongPassword(try JSONEncoder().encode(broken))

        let badSalt = AccountsFileStruct(exportKDF: ExportKDF(iterations: BackupWriter.iterations, salt: "!!!"), iv: file.iv, accounts: payload)
        await expectWrongPassword(try JSONEncoder().encode(badSalt))
    }

    func testV7KeyCheckOnly() async throws {
        let salt = "0123456789abcdef"
        let key = try await FileCrypto.deriveKey(password: password, salt: Data(salt.utf8), iterations: 4096)
        let iv = [UInt8](repeating: 0x22, count: 16)
        let plain = try JSONEncoder().encode(AccountData(name: "k", issuer: "k", secret: Data([1])))
        let aes = try AES(key: [UInt8](key), blockMode: GCM(iv: iv, mode: .combined), padding: .noPadding)
        let kvc = Data(try aes.encrypt([UInt8](plain)))
        let header = PublicEncryptData(salt: salt, iv_kvc: iv, kvc: kvc, params: .legacy)
        let file = V7KVCFile(publicEncryptData: header, iv: iv)
        let data = try JSONEncoder().encode(file)
        let opened = try await BackupReader.accounts(from: data, password: password)
        XCTAssertEqual(opened, [])
        await expectWrongPassword(data, password: "wrong password!!")
    }

    func testLegacyWrongPassword() async throws {
        await expectWrongPassword(try fixture("legacy_codes.o2fa"), password: "wrong password!!")
    }

    func testEmptySealReadsBack() async throws {
        let file = try await BackupWriter.seal(accounts: [], password: password)
        let opened = try await BackupReader.accounts(from: try JSONEncoder().encode(file), password: password)
        XCTAssertEqual(opened, [])
    }

    func testKDFParamsAllowed() {
        XCTAssertTrue(KDFParams.isAllowed(.legacy))
        XCTAssertTrue(KDFParams.isAllowed(.current))
        XCTAssertFalse(KDFParams.isAllowed(KDFParams(version: 9, iterations: 1, cipherVersion: 9, saltIsBase64: true)))
    }

    func testFileCrypto() async throws {
        let key = Data(repeating: 0xAB, count: 32)
        let plain = Data("payload".utf8)
        let aad = Data("aad".utf8)
        let sealed = try FileCrypto.seal(plaintext: plain, key: key, aad: aad)
        XCTAssertEqual(FileCrypto.open(iv: sealed.iv, payload: sealed.ciphertext, key: key, cipherVersion: 2, aad: aad), plain)
        XCTAssertNil(FileCrypto.open(iv: sealed.iv, payload: sealed.ciphertext, key: key, cipherVersion: 2, aad: Data("other".utf8)))
        XCTAssertEqual(FileCrypto.saltData(stored: Data("salt".utf8).base64EncodedString(), isBase64: true), Data("salt".utf8))
        XCTAssertEqual(FileCrypto.saltData(stored: "plain", isBase64: false), Data("plain".utf8))
        XCTAssertNil(FileCrypto.saltData(stored: "", isBase64: false))
    }

    private func expectWrongPassword(_ data: Data, password: String? = nil) async {
        do {
            _ = try await BackupReader.accounts(from: data, password: password ?? self.password)
            XCTFail("expected wrongPassword")
        } catch BackupReadError.wrongPassword {} catch { XCTFail("\(error)") }
    }

    private func fixture(_ name: String) throws -> Data {
        let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: name, withExtension: nil)
        return try Data(contentsOf: try XCTUnwrap(url))
    }
}

private struct V7KVCFile: Encodable {
    let core_version = "7.0.0"
    let publicEncryptData: PublicEncryptData
    let iv: [UInt8]
}
