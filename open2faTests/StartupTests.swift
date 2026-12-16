import LocalAuthentication
import SwiftData
import XCTest
@testable import open2fa

@MainActor
final class StartupTests: AppTestCase {
    func testAppEmbedsRealmSwiftForLaunchOutsideXcode() throws {
        // The simulator can resolve @rpath from DerivedData even if the device app is missing the framework.
        let frameworks = try XCTUnwrap(Bundle.main.privateFrameworksURL)
        let realm = try XCTUnwrap(Bundle(url: frameworks.appendingPathComponent("RealmSwift.framework")))
        let executable = try XCTUnwrap(realm.executableURL)
        XCTAssertEqual(executable.lastPathComponent, "RealmSwift")
        let attributes = try executable.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        XCTAssertEqual(attributes.isRegularFile, true)
        XCTAssertGreaterThan(try XCTUnwrap(attributes.fileSize), 0)
    }

    func testIndependentGraphsKeepSettingsVaultsAndKeysSeparate() async throws {
        let other = makeTestDependencies()
        defer { other.tearDown() }
        env.preferences.set(true, for: .hideCodesUntilTap)
        env.preferences.set(true, forKey: .cloudSync)
        let left = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: true)
        let right = try await other.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        XCTAssertNotEqual(left.dek, right.dek)
        XCTAssertEqual(try env.storage.vaultHeader(), left.header)
        XCTAssertEqual(try other.storage.vaultHeader(), right.header)
        XCTAssertFalse(other.preferences.bool(.hideCodesUntilTap))
        XCTAssertFalse(other.preferences.get(key: .cloudSync))
        XCTAssertTrue(env.preferences.get(key: .biometricKeyStored))
        XCTAssertFalse(other.preferences.get(key: .biometricKeyStored))
        XCTAssertEqual(try env.keychain.getKey(context: LAContext()), left.dek)
        XCTAssertNil(try other.keychain.getKey(context: LAContext()))
        XCTAssertNotEqual(other.folder, env.folder)
    }

    func testPasswordLoginRejectsDamagedCloudReplacementAndStartupRetriesAfterRepair() async throws {
        let session = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: true)
        let context = try env.storage.context()
        let preview = CloudVaultPreview(account: env.cloud.accountID, header: session.header, legacy: [])
        let job = CloudReplacement(id: UUID(), preview: preview, target: nil, binding: nil, manifest: [:])
        let broken = try StoredCloudReplacement(job)
        broken.data = Data([0xff])
        context.insert(broken)
        try context.save()
        let graph = restartedGraph(storage: env.storage)
        graph.bootstrap()
        let app = AppModel(dependencies: graph)
        guard case .needsRecovery = graph.vault.state() else { return XCTFail("damaged replacement looked like an empty journal") }
        do {
            try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
            XCTFail("opened despite unreadable replacement")
        } catch VaultUnlockError.needsRecovery {}
        assertClosed(app)
        // The metadata can also become unreadable after a valid DEK has already been obtained.
        do {
            try await app.finishUnlock(session, attempt: app.beginUnlock())
            XCTFail("partially installed session survived the failed read")
        } catch VaultUnlockError.needsRecovery {}
        assertClosed(app)

        context.delete(broken)
        try context.save()
        app.retryStartup()
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(app.phase, .unlocked)
        app.lock()
    }

    func testBiometricLoginRejectsDamagedCloudBindingBeforePromptAndKeepsKey() async throws {
        let session = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: true)
        let context = try env.storage.context()
        let row = try XCTUnwrap(context.fetch(FetchDescriptor<StoredVaultHeader>()).first)
        row.cloudBinding = Data([0xff])
        try context.save()
        let graph = restartedGraph(storage: env.storage)
        graph.bootstrap()
        let app = AppModel(dependencies: graph)
        let prompts = env.biometrics.calls
        do {
            try await app.unlockWithBiometrics()
            XCTFail("opened despite unreadable binding")
        } catch VaultUnlockError.needsRecovery {}
        assertClosed(app)
        XCTAssertEqual(env.biometrics.calls, prompts)
        XCTAssertEqual(try env.keychain.getKey(context: LAContext()), session.dek)
        XCTAssertEqual(try env.storage.vaultHeader(), session.header)
    }

    func testSupersededUnlockCannotFinishOrCloseNewSessionAfterDecryption() async throws {
        var replaceOwner: (() -> Void)?
        let store = VaultStore(inMemory: true, defaults: env.defaults) { point in
            if point == .readAccounts, let action = replaceOwner {
                replaceOwner = nil
                action()
            }
        }
        let session = try TestVault.fastSession(storage: store)
        let graph = restartedGraph(storage: store)
        let app = AppModel(dependencies: graph)
        var newEditor: AccountEditorModel?
        replaceOwner = {
            app.lock()
            app.installPreviewSession(session)
            newEditor = app.editor
        }
        do {
            try await app.finishUnlock(session, attempt: app.beginUnlock())
            XCTFail("stale unlock completed")
        } catch AccountEditorError.locked {}
        XCTAssertNotNil(newEditor)
        XCTAssertTrue(app.editor === newEditor)
        XCTAssertEqual(app.phase, .unlocked)
        XCTAssertNotNil(graph.sync.openSession())
        app.lock()
    }

    private func assertClosed(_ app: AppModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.phase, .locked, file: file, line: line)
        XCTAssertNil(app.editor, file: file, line: line)
        XCTAssertNil(app.settings, file: file, line: line)
        XCTAssertTrue(app.codes.accountData.isEmpty, file: file, line: line)
        XCTAssertNil(app.dependencies.sync.openSession(), file: file, line: line)
    }

    private func restartedGraph(storage: VaultStore) -> Dependencies {
        let vault = VaultService(keychain: env.keychain, storage: storage, cloud: env.cloud, biometrics: env.biometrics, cloudEnabled: { false })
        return Dependencies(vault: vault, storage: storage, keychain: env.keychain,
                            sync: SyncCoordinator(storage: storage, cloud: env.cloud, syncingEnabled: false),
                            clock: env.dependencies.clock, cloud: env.cloud, biometrics: env.biometrics, extensionFolder: env.folder)
    }

    func testDiskFailureDoesNotResetKeychainAndStartupCanRetryOnSameGraph() async throws {
        let parent = env.folder.appendingPathComponent("temporarily-unavailable")
        try Data().write(to: parent)
        let url = parent.appendingPathComponent("vault.store")
        let storage = VaultStore(inMemory: false, url: url, legacyRealmURL: env.folder.appendingPathComponent("missing.realm"),
                                 defaults: env.defaults)
        let vault = VaultService(keychain: env.keychain, storage: storage, cloud: env.cloud, biometrics: env.biometrics, cloudEnabled: { false })
        let graph = Dependencies(vault: vault, storage: storage, keychain: env.keychain,
                                 sync: SyncCoordinator(storage: storage, cloud: env.cloud, syncingEnabled: false),
                                 clock: env.dependencies.clock, cloud: env.cloud, biometrics: env.biometrics, extensionFolder: env.folder)
        try env.keychain.setSalt(salt: "leftover")
        XCTAssertFalse(storage.migrationFailed)
        XCTAssertThrowsError(try storage.vaultHeader())
        graph.bootstrap()
        XCTAssertTrue(storage.migrationFailed)
        XCTAssertEqual(try env.keychain.getSalt(), "leftover")
        guard case .needsRecovery = vault.state() else { return XCTFail("unavailable disk must block onboarding") }

        try FileManager.default.removeItem(at: parent)
        env.keychain.failRemovals = true
        graph.bootstrap()
        XCTAssertNil(try storage.vaultHeader())
        guard case .keychainUnavailable = vault.state() else { return XCTFail("cleanup failure must block onboarding") }
        env.keychain.failRemovals = false
        let app = AppModel(dependencies: graph)
        let login = LoginViewModel(app: app)
        XCTAssertTrue(login.needsRecovery)
        login.cloudSyncAvailable = false
        login.retryStartup()
        XCTAssertEqual(app.phase, .onboarding)
        XCTAssertTrue(login.isFirstRun)
        XCTAssertFalse(login.needsRecovery)
        XCTAssertNil(try env.keychain.getSalt())

        // Retrying starts the initial cloud lookup. It checks the local vault
        // again on completion. Keep the disk store alive until then.
        await waitUntil { login.cloudSyncAvailable }
        XCTAssertFalse(login.showCloudLoadedAlert)

        try env.keychain.setSalt(salt: "after-start")
        graph.bootstrap()
        XCTAssertEqual(try env.keychain.getSalt(), "after-start")
    }
}
