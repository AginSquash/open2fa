import XCTest
@testable import open2fa

@MainActor
final class VaultTransferTests: AppTestCase {
    func testIndependentClientReadsUIExportAndCanRestoreItWithoutAnAppModel() async throws {
        let source = AppModel(dependencies: env.dependencies)
        try await source.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        let account = Sample.totp(name: "Source")
        let hotp = Sample.hotp(counter: 42)
        try source.importAccounts([account, hotp])
        let settings = try XCTUnwrap(source.settings)
        let first = try await settings.exportBackup(password: TestVault.password)
        let document = try O2FADocument(data: first.data)
        let path = env.folder.appendingPathComponent("roundtrip.o2fa")
        try document.data.write(to: path)
        let data = try Data(contentsOf: path)
        XCTAssertEqual(first.data, data)
        let other = makeTestDependencies()
        defer { other.tearDown() }

        let importer = VaultImport(vault: other.vault, repository: nil)
        let proposal = try await importer.prepare(backup: data, password: TestVault.password)
        let restored = try await importer.commit(proposal, confirmedUpdates: [], newVaultPassword: "second vault password", saveKey: false)
        XCTAssertEqual(restored.added, 2)
        let recovered = try XCTUnwrap(proposal.preview.added.first { $0.id == hotp.id })
        XCTAssertEqual(recovered.secret, hotp.secret)
        XCTAssertEqual(recovered.counter, hotp.counter)
        XCTAssertEqual(recovered.algorithm, hotp.algorithm)
        XCTAssertEqual(recovered.digits, hotp.digits)
        XCTAssertEqual(recovered.type, .HOTP)
        let repository = AccountRepository(storage: other.storage)
        repository.bind(try XCTUnwrap(restored.session)) {}
        let access = VaultAuthorization(vault: other.vault, repository: repository)
        let token = try await access.authorizeSecret(id: account.id, password: "second vault password")
        XCTAssertEqual(try access.revealSecret(id: account.id, authorization: token).name, account.name)
        XCTAssertThrowsError(try settings.revealSecret(id: account.id, authorization: token))

        let second = try await access.exportBackup(password: "second vault password")
        XCTAssertEqual(second.count, first.count)
        let date = Date(timeIntervalSince1970: 12345)
        access.backupFileSaved(at: date)
        XCTAssertEqual(other.dependencies.preferences.date(.lastBackup), date)
        XCTAssertNil(env.dependencies.preferences.date(.lastBackup))
        repository.close()
        XCTAssertThrowsError(try access.revealSecret(id: account.id, authorization: token))
    }

    func testRetainedBiometricApprovalIsInvalidAfterTheCallerClosesTheVault() async throws {
        let session = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: true)
        let repository = AccountRepository(storage: env.storage)
        repository.bind(session) {}
        repository.suspendCrypto()
        let reauthentication = VaultReauthentication(vault: env.vault, repository: repository, biometrics: env.biometrics)
        let approved = await reauthentication.authenticate()
        XCTAssertTrue(approved)
        repository.close()
        XCTAssertFalse(reauthentication.restore())
        let afterClose = await reauthentication.authenticate()
        XCTAssertFalse(afterClose)
        XCTAssertNil(repository.activeSession)
    }

    func testPendingImportExpiresWhenTheSessionChangesOrAnotherClientConfirms() async throws {
        let account = Sample.totp(name: "stale")
        let file = try await BackupWriter.seal(accounts: [account], password: TestVault.password)
        let repository = AccountRepository(storage: env.storage)
        let session = try TestVault.fastSession(storage: env.storage)
        repository.bind(session) {}
        let importer = VaultImport(vault: env.vault, repository: repository)
        let preview = try await importer.prepare(backup: JSONEncoder().encode(file), password: TestVault.password)
        let other = makeTestDependencies()
        defer { other.tearDown() }
        do {
            _ = try await VaultImport(vault: other.vault, repository: nil).commit(preview, confirmedUpdates: [],
                                                                                 newVaultPassword: TestVault.password, saveKey: false)
            XCTFail("A second vault accepted the original proposal")
        } catch AccountEditorError.locked {}
        repository.close()
        repository.bind(session) {}
        do {
            _ = try await importer.commit(preview, confirmedUpdates: [], newVaultPassword: "", saveKey: false)
            XCTFail("A new session accepted the old proposal")
        } catch AccountEditorError.locked {}
        XCTAssertTrue(try env.storage.accounts().isEmpty)
        XCTAssertNil(try other.storage.vaultHeader())
    }
}
