import XCTest
import CryptoSwift
@testable import Open2FACore

final class BackupTests: XCTestCase {
    private let password = "correct horse battery"

    func testSelectionDeterminesFinalIdentityRegardlessOfFileOrder() {
        let local = AccountData(id: "A", type: .HOTP, name: "test", issuer: "demo", secret: Data([1]), counter: 1)
        var change = local
        change.secret = Data([2])
        for reverse in [false, true] {
            for sameAsOld in [false, true] {
                let b = AccountData(id: "B", type: .HOTP, name: local.name, issuer: local.issuer,
                                    secret: sameAsOld ? local.secret : change.secret, counter: 25)
                let preview = ImportPlan(incoming: reverse ? [b, change] : [change, b], existing: [local])
                XCTAssertEqual(preview.added.map(\.id), sameAsOld ? [] : ["B"])
                XCTAssertEqual(preview.omitted, sameAsOld ? 2 : 1)
                let result = preview.resolving(["A"])
                XCTAssertEqual(result.added.map(\.id), sameAsOld ? ["B"] : [])
                XCTAssertEqual(result.accepted.first?.counter, sameAsOld ? 1 : 25)
                XCTAssertEqual(result.added.first?.counter, sameAsOld ? 25 : nil)
                XCTAssertEqual(result.added.count + result.accepted.count + result.omitted, 2)
                XCTAssertEqual(result.resolving([]).added, preview.added)
            }
        }
    }

    func testPasswordConfirmationMatchesActualKeyBytes() async throws {
        let a = "Caf\u{e9}-bridge-2026"
        let b = "Cafe\u{301}-bridge-2026"
        XCTAssertEqual(a, b)
        XCTAssertFalse(VaultCryptography.passwordsMatch(a, b))
        XCTAssertTrue(VaultCryptography.passwordsMatch(a, a))
        let salt = Data(repeating: 1, count: 16)
        let first = try await VaultCryptography.deriveKey(password: a, salt: salt, iterations: BackupWriter.iterations)
        let second = try await VaultCryptography.deriveKey(password: b, salt: salt, iterations: BackupWriter.iterations)
        XCTAssertNotEqual(first, second)
    }

    func testExportValidatesFinalBytesAtReaderBoundary() throws {
        let limit = BackupReader.byteLimit
        for size in [limit - 1, limit] {
            let bytes = Data(repeating: 1, count: size)
            XCTAssertEqual(try BackupWriter.checked(bytes), bytes)
        }
        XCTAssertThrowsError(try BackupWriter.checked(Data(count: limit + 1))) {
            XCTAssertEqual($0 as? BackupWriter.WriteError, .tooLarge)
        }
    }

    func testOversizedEncryptedExportRefusesTwentyThousandRows() async throws {
        let issuer = String(repeating: "s", count: 1050)
        let rows = (0..<20_000).map {
            AccountData(name: "row-\($0)", issuer: issuer, secret: Data(repeating: 6, count: 16))
        }
        do {
            _ = try await BackupWriter.export(accounts: rows, password: password)
            XCTFail("An oversized file must not reach the document picker")
        } catch BackupWriter.WriteError.tooLarge { }
    }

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

    func testAuthenticatedBackupReportsInvalidRowsAndRetainsValidRows() async throws {
        let valid = AccountData(name: "valid", issuer: "example", secret: Data([1]))
        var invalid = valid
        invalid.digits = 0
        let file = try await BackupWriter.seal(accounts: [invalid, valid], password: password)
        let result = try await BackupReader.read(JSONEncoder().encode(file), password: password)
        XCTAssertEqual(result.accounts.map(\.id), [valid.id])
        XCTAssertEqual(result.skipped, 1)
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
        await expectError(try JSONEncoder().encode(iterations), .wrongFormat)

        var bytes = [UInt8](payload)
        bytes[0] ^= 0xff
        let broken = AccountsFileStruct(exportKDF: kdf, iv: file.iv, accounts: Data(bytes))
        await expectWrongPassword(try JSONEncoder().encode(broken))

        let badSalt = AccountsFileStruct(exportKDF: ExportKDF(iterations: BackupWriter.iterations, salt: "!!!"), iv: file.iv, accounts: payload)
        await expectError(try JSONEncoder().encode(badSalt), .wrongFormat)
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

    func testUnknownVersionAndMalformedEnvelopeAreDistinctFromAuthenticationFailure() async throws {
        await expectError(Data(#"{"core_version":"99.0.0"}"#.utf8), .unsupportedVersion)
        await expectError(Data(#"{"core_version":"8.0.0","iv":[]}"#.utf8), .wrongFormat)
        await expectError(Data(repeating: 0, count: BackupReader.byteLimit + 1), .tooLarge)
    }

    private func expectError(_ data: Data, _ expected: BackupReadError) async {
        do { _ = try await BackupReader.read(data, password: password); XCTFail() }
        catch let error as BackupReadError { XCTAssertEqual(error, expected) }
        catch { XCTFail("\(error)") }
    }

    func testImportPlanPreservesHOTPAndQuarantinesDivergentIDsInsideFile() {
        var local = AccountData(id: "stable", type: .HOTP, name: "new", issuer: "svc", secret: Data([1]), counter: 19)
        let created = local.creation_date
        var old = local
        old.name = "old"
        old.counter = 3
        let alias = AccountData(id: "alias", type: .HOTP, name: "new", issuer: "svc", secret: Data([1]), counter: 9, created: created)
        let plan = ImportPlan(incoming: [old, alias], existing: [local])
        XCTAssertTrue(plan.added.isEmpty)
        XCTAssertEqual(plan.updates.map(\.id), ["stable"])
        XCTAssertEqual(plan.updates.first?.counter, 19)
        XCTAssertEqual(plan.skipped, 1)
        let renamedAlias = AccountData(id: "renamed-alias", type: .HOTP, name: old.name, issuer: old.issuer,
                                       secret: old.secret, counter: 23, created: created)
        let renamed = ImportPlan(incoming: [renamedAlias, old], existing: [local], confirmed: [local.id])
        XCTAssertTrue(renamed.added.isEmpty)
        XCTAssertEqual(renamed.updates.map(\.id), [local.id])
        XCTAssertEqual(renamed.updates.first?.counter, 23)
        XCTAssertEqual(renamed.skipped, 1)
        local.name = "different"
        let ambiguous = ImportPlan(incoming: [old, local], existing: [])
        XCTAssertTrue(ambiguous.added.isEmpty)
        XCTAssertEqual(ambiguous.blocked.count, 2)
        let duplicates = ImportPlan(incoming: [old, old], existing: [])
        XCTAssertEqual(duplicates.added.count, 1)
        XCTAssertEqual(duplicates.skipped, 1)
    }

    func testLegacyAccountsKeepStableIDOnRepeatRead() async throws {
        let data = try fixture("legacy_codes.o2fa")
        let first = try await BackupReader.read(data, password: password)
        let second = try await BackupReader.read(data, password: password)
        XCTAssertEqual(first.accounts.map(\.id), second.accounts.map(\.id))
        XCTAssertEqual(first.skipped, 0)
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
