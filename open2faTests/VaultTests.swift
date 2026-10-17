import XCTest
import RealmSwift
import CryptoSwift
@testable import open2fa

@MainActor
final class VaultTests: XCTestCase {
    private let password = "correct horse battery"
    private var storage: StorageService!
    private var keychain: KeychainService!

    override func setUp() async throws {
        storage = StorageService(inMemory: true)
        try storage.realm?.write { storage.realm?.deleteAll() }
        keychain = KeychainService(inMemory: true)
        keychain.reset()
        VaultService.storage = storage
        VaultService.keychain = keychain
        UserDefaultsService.set(false, forKey: .alreadyInited)
        UserDefaultsService.set(false, forKey: .cloudSync)
    }

    override func tearDown() async throws {
        keychain.reset()
        try storage.realm?.write { storage.realm?.deleteAll() }
    }

    private func crypto(_ session: VaultSession) -> CryptoService {
        CryptoService(key: session.dek, legacyKey: session.legacyKey)
    }

    private func store(_ account: AccountData, with crypto: CryptoService) throws -> AccountObject {
        let object = AccountObject(account, cm: crypto)
        XCTAssertNotNil(object.account_data)
        try storage.realm?.write { storage.realm?.add(object, update: .all) }
        return object
    }

    // MARK: Create / unlock

    func testCreateThenUnlock() async throws {
        let created = try await VaultService.unlock(password: password, saveKey: false, enforcePolicy: true)
        guard case .v2 = VaultService.state() else { return XCTFail("expected v2 state") }
        XCTAssertEqual(created.dek.count, 32)

        let again = try await VaultService.unlock(password: password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(again.dek, created.dek)

        do {
            _ = try await VaultService.unlock(password: "wrong password!!", saveKey: false, enforcePolicy: false)
            XCTFail("wrong password must fail")
        } catch VaultUnlockError.wrongPassword {}
    }

    func testWeakPasswordRejectedOnCreate() async {
        do {
            _ = try await VaultService.unlock(password: "short", saveKey: false, enforcePolicy: true)
            XCTFail("expected weakPassword")
        } catch VaultUnlockError.weakPassword {} catch { XCTFail("\(error)") }
    }

    func testMissingHeaderOnInitedVaultNeedsRecovery() async {
        UserDefaultsService.set(true, forKey: .alreadyInited)
        do {
            _ = try await VaultService.unlock(password: password, saveKey: false, enforcePolicy: false)
            XCTFail("must not silently create a new vault")
        } catch VaultUnlockError.needsRecovery {} catch { XCTFail("\(error)") }
    }

    // MARK: Records

    func testRecordRoundtripAndAADBinding() async throws {
        let session = try await VaultService.unlock(password: password, saveKey: false, enforcePolicy: true)
        let cm = crypto(session)
        let account = AccountData(name: "n", issuer: "i", secret: Data([1, 2, 3, 4]))
        let object = try store(account, with: cm)

        XCTAssertEqual(AccountData(object, cm: cm)?.secret, account.secret)

        // The same ciphertext moved to another record id must not open.
        let moved = AccountObject()
        moved.id = UUID().uuidString
        moved.iv = object.iv
        moved.account_data = object.account_data
        moved.cipherVersion = object.cipherVersion
        XCTAssertNil(AccountData(moved, cm: cm))
    }

    func testWrongDEKCannotReadRecords() async throws {
        let session = try await VaultService.unlock(password: password, saveKey: false, enforcePolicy: true)
        let object = try store(AccountData(name: "n", issuer: "", secret: Data([9])), with: crypto(session))
        let other = CryptoService(key: try CryptoService.randomBytes(32))
        XCTAssertNil(AccountData(object, cm: other))
    }

    // MARK: Password change

    func testChangePasswordRewrapsWithoutTouchingRecords() async throws {
        let session = try await VaultService.unlock(password: password, saveKey: false, enforcePolicy: true)
        let object = try store(AccountData(name: "n", issuer: "i", secret: Data([7, 7])), with: crypto(session))
        let before = (object.iv, object.account_data)

        let newPassword = "another long passphrase"
        let updated = try await VaultService.changePassword(current: password, newPassword: newPassword, session: session)
        XCTAssertEqual(updated.dek, session.dek)
        XCTAssertEqual(updated.header.revision, session.header.revision + 1)
        XCTAssertEqual(object.iv, before.0)
        XCTAssertEqual(object.account_data, before.1)

        do {
            _ = try await VaultService.unlock(password: password, saveKey: false, enforcePolicy: false)
            XCTFail("old password must stop working")
        } catch VaultUnlockError.wrongPassword {}
        let reopened = try await VaultService.unlock(password: newPassword, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(reopened.dek, session.dek)
        XCTAssertNotNil(AccountData(object, cm: crypto(reopened)))
    }

    func testChangePasswordRejectsWrongCurrentAndWeakNew() async throws {
        let session = try await VaultService.unlock(password: password, saveKey: false, enforcePolicy: true)
        do {
            _ = try await VaultService.changePassword(current: "nope nope nope", newPassword: "another long passphrase", session: session)
            XCTFail()
        } catch VaultUnlockError.wrongPassword {}
        do {
            _ = try await VaultService.changePassword(current: password, newPassword: "short", session: session)
            XCTFail()
        } catch VaultUnlockError.weakPassword {}
    }

    func testHeaderRejectsForeignDEK() async throws {
        let session = try await VaultService.unlock(password: password, saveKey: false, enforcePolicy: true)
        XCTAssertTrue(session.header.dekMatches(session.dek))
        XCTAssertFalse(session.header.dekMatches(try CryptoService.randomBytes(32)))
    }

    // MARK: v1 -> v2

    /// What the released app (master) left behind: salt string, 4096-round key, CryptoSwift GCM with a 16-byte IV.
    private func seedV1Vault(accounts: [AccountData]) throws -> Data {
        let salt = "AbCdEfGhIjKlMnOp"
        let v1Key = try PKCS5.PBKDF2(password: Array(password.utf8), salt: Array(salt.utf8),
                                      iterations: 4096, keyLength: 32, variant: .sha2(.sha256)).calculate()
        func sealV1(_ plain: Data) throws -> (iv: [UInt8], ct: Data) {
            let iv = AES.randomIV(AES.blockSize)
            let aes = try AES(key: v1Key, blockMode: GCM(iv: iv, mode: .combined), padding: .noPadding)
            return (iv, Data(try aes.encrypt([UInt8](plain))))
        }
        keychain.setSalt(salt: salt)
        let kvcPlain = try JSONEncoder().encode(AccountData(name: "k", issuer: "k", secret: Data([1])))
        let kvc = try sealV1(kvcPlain)
        keychain.setIV_KVC(iv: kvc.iv)
        keychain.setKVC(kvc: kvc.ct)
        keychain.saveParams(.legacy)

        for account in accounts {
            let sealed = try sealV1(try JSONEncoder().encode(account))
            let object = AccountObject()
            object.id = account.id
            object.iv = Data(sealed.iv)
            object.account_data = sealed.ct
            object.cipherVersion = 1
            try storage.realm?.write { storage.realm?.add(object, update: .all) }
        }
        return Data(v1Key)
    }

    func testMigrationFromV1KeepsEveryAccount() async throws {
        let accounts = (0..<3).map { AccountData(name: "acc\($0)", issuer: "iss", secret: Data([UInt8($0), 5, 5])) }
        _ = try seedV1Vault(accounts: accounts)
        guard case .v1 = VaultService.state() else { return XCTFail("expected v1") }

        do {
            _ = try await VaultService.unlock(password: "wrong password!!", saveKey: false, enforcePolicy: false)
            XCTFail()
        } catch VaultUnlockError.wrongPassword {}
        guard case .v1 = VaultService.state() else { return XCTFail("a failed attempt must not migrate") }

        let session = try await VaultService.unlock(password: password, saveKey: false, enforcePolicy: false)
        guard case .v2 = VaultService.state() else { return XCTFail("expected v2") }
        XCTAssertFalse(keychain.hasV1Vault)
        XCTAssertNil(keychain.getSalt())

        let cm = crypto(session)
        let objects = storage.fetch(by: AccountObject.self)
        XCTAssertEqual(objects.count, 3)
        for object in objects {
            XCTAssertEqual(object.cipherVersion, 2)
            XCTAssertNotNil(AccountData(object, cm: cm))
        }
        XCTAssertEqual(Set(objects.compactMap { AccountData($0, cm: cm)?.secret }), Set(accounts.map(\.secret)))

        // Next launch: plain v2 unlock.
        let again = try await VaultService.unlock(password: password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(again.dek, session.dek)
    }

    func testV1RecordFromOldClientStaysReadableAfterMigration() async throws {
        let first = AccountData(name: "a", issuer: "", secret: Data([1]))
        let v1Key = try seedV1Vault(accounts: [first])
        let session = try await VaultService.unlock(password: password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(session.legacyKey, v1Key)

        // An old client pushes another v1 record afterwards.
        let late = AccountData(name: "late", issuer: "", secret: Data([4, 2]))
        let iv = AES.randomIV(AES.blockSize)
        let enc = try AES(key: [UInt8](v1Key), blockMode: GCM(iv: iv, mode: .combined), padding: .noPadding)
        let object = AccountObject()
        object.id = late.id
        object.iv = Data(iv)
        object.account_data = Data(try enc.encrypt([UInt8](try JSONEncoder().encode(late))))
        object.cipherVersion = 1

        XCTAssertEqual(AccountData(object, cm: crypto(session))?.secret, late.secret)

        // A reopened session (from the header alone) can still read it.
        let reopened = try await VaultService.unlock(password: password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(AccountData(object, cm: crypto(reopened))?.secret, late.secret)
    }

    // MARK: Backup

    func testBackupRoundtripAndWrongPassword() async throws {
        let accounts = [AccountData(name: "x", issuer: "y", secret: Data([3, 3, 3]))]
        let file = try await VaultService.sealBackup(accounts: accounts, password: password)
        XCTAssertEqual(file.core_version, "8.0.0")
        XCTAssertNil(file.publicEncryptData)

        // Survives the on-disk JSON round trip.
        let decoded = try JSONDecoder().decode(AccountsFileStruct.self, from: try JSONEncoder().encode(file))
        let kdf = try XCTUnwrap(decoded.exportKDF)
        let salt = try XCTUnwrap(Data(base64Encoded: kdf.salt))

        func open(_ pass: String) async throws -> [AccountData]? {
            let key = try await CryptoService.deriveKey(password: pass, salt: salt, iterations: kdf.iterations)
            let cm = CryptoService(key: key)
            guard let plain = cm.decrypt(iv: Data(decoded.iv), payload: try XCTUnwrap(decoded.accounts),
                                         cipherVersion: 2, aad: VaultService.backupAAD) else { return nil }
            return try JSONDecoder().decode([AccountData].self, from: plain)
        }
        let opened = try await open(password)
        XCTAssertEqual(opened?.first?.secret, accounts[0].secret)
        let wrong = try await open("not the password!!")
        XCTAssertNil(wrong)
    }
}
