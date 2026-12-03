import Foundation
import LocalAuthentication
import SwiftUI

@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case onboarding
        case locked
        case unlocked
    }

    private(set) var phase: Phase
    let dependencies: Dependencies
    let codes: CodesListModel
    private(set) var editor: AccountEditorModel?
    private(set) var settings: SettingsModel?
    var pendingImportURL: URL?
    var cloudConnectionMessage: String?

    private(set) var presentationGeneration = UUID()
    private var session: VaultSession? { repository?.activeSession }
    private var repository: AccountRepository?
    private var lockController: LockController?
    private var pendingAuthentication: LAContext?
    private var authenticationEpoch = UUID()
    private var timer: Timer?

    init(dependencies: Dependencies) {
        self.dependencies = dependencies
        self.codes = CodesListModel(clock: dependencies.clock)
        switch dependencies.vault.state() {
        case .uninitialized where !UserDefaultsService.get(key: .alreadyInited):
            phase = .onboarding
        default:
            phase = .locked
        }
        dependencies.sync.openSession = { [weak self] in
            guard let self, phase == .unlocked, codes.isActive else { return nil }
            return session
        }
    }

    func unlock(password: String, saveKey: Bool, enforcePolicy: Bool) async throws {
        let attempt = presentationGeneration
        let session = try await dependencies.vault.unlock(password: password, saveKey: saveKey, enforcePolicy: enforcePolicy)
        guard attempt == presentationGeneration else { throw AccountEditorError.locked }
        try await finishUnlock(session)
        resumeCloudIfEnabled(password: password)
    }

    func unlockWithBiometrics() async throws {
        let attempt = presentationGeneration
        let session = try await dependencies.vault.unlockWithBiometrics()
        guard attempt == presentationGeneration else { throw AccountEditorError.locked }
        try await finishUnlock(session)
        resumeCloudIfEnabled(password: nil)
    }

    private func resumeCloudIfEnabled(password: String?) {
        guard UserDefaultsService.get(key: .cloudSync), let repository,
              (try? dependencies.storage.cloudReplacement()) == nil else { return }
        let operation = repository.generation
        Task {
            do {
                guard let binding = try dependencies.storage.cloudBinding() else {
                    // Older installations need an explicit attachment in Settings.
                    UserDefaultsService.set(false, forKey: .cloudSync)
                    return
                }
                guard try await dependencies.cloud.accountIdentifier() == binding.accountID else {
                    dependencies.sync.accountDidChange()
                    return
                }
                guard self.repository === repository, repository.generation == operation, repository.activeSession != nil else { return }
                try await connectCloud(password: password, account: binding.accountID, allowClaim: false)
            } catch VaultUnlockError.headerConflict {
                cloudConnectionMessage = VaultUnlockError.headerConflict.userFacingMessage
            } catch {
                // Local unlock stays available offline. A later connection retries verification.
                dependencies.sync.connectionFailed(error)
            }
        }
    }

    func finishUnlock(_ session: VaultSession) async throws {
        open(session)
        if try dependencies.storage.cloudReplacement() != nil {
            Task {
                do { try await dependencies.sync.replacement.resume(session: try self.repository?.currentSession()) }
                catch { cloudConnectionMessage = error.localizedDescription }
            }
        } else if let binding = try dependencies.storage.cloudBinding(), binding.matches(session.header) {
            try dependencies.sync.inbox.drain(scope: binding.stateIdentifier, session: session)
        }
        let verifiedRows = try await reload()
        if phase == .unlocked, let verifiedRows {
            // A changed snapshot or a filesystem error leaves cleanup pending.
            try? dependencies.storage.deleteLegacyFileIfPending(verifiedLiveRows: verifiedRows, header: session.header)
        }
    }

    func connectCloud(password: String?, account: String? = nil, allowClaim: Bool = true) async throws {
        guard let repository else { throw AccountEditorError.locked }
        let current = try repository.currentSession()
        let operation = repository.generation
        let updated = try await dependencies.connection.connect(session: current, password: password, account: account, allowClaim: allowClaim)
        guard self.repository === repository, repository.generation == operation, repository.activeSession != nil else {
            throw AccountEditorError.locked
        }
        repository.resume(updated)
        settings?.adopt(updated)
        UserDefaultsService.set(true, forKey: .cloudSync)
        await dependencies.sync.startVerified(pull: true)
    }

    private func recoverFromReadFailure() {
        dependencies.sync.stop()
        lock()
    }

    func lock() {
        presentationGeneration = UUID()
        dependencies.connection.cancelPendingConnection()
        timer?.invalidate()
        timer = nil
        lockController = nil
        authenticationEpoch = UUID()
        pendingAuthentication?.invalidate()
        pendingAuthentication = nil
        repository?.close()
        repository = nil
        editor = nil
        settings = nil
        codes.wipe()
        phase = .locked
    }

    func noteScenePhase(_ phase: ScenePhase) {
        let shim: ScenePhaseShim
        switch phase {
        case .active: shim = .active
        case .inactive: shim = .inactive
        case .background: shim = .background
        @unknown default: shim = .inactive
        }
        if shim == .background {
            authenticationEpoch = UUID()
            pendingAuthentication?.invalidate()
            pendingAuthentication = nil
            if lockController == nil { presentationGeneration = UUID() }
        }
        lockController?.scenePhaseChanged(shim)
    }

    func importAccounts(_ accounts: [AccountData]) throws {
        guard let editor else { throw AccountEditorError.locked }
        let preview = editor.previewImport(accounts)
        try editor.commitImport(preview)
        publishExtensions()
    }

    private func open(_ session: VaultSession) {
        presentationGeneration = UUID()
        repository?.close()
        let repository = AccountRepository(storage: dependencies.storage, onReadFailure: { [weak self] in
            self?.recoverFromReadFailure()
        })
        self.repository = repository
        let editor = AccountEditorModel(repository: repository, codes: codes)
        self.editor = editor
        settings = SettingsModel(vault: dependencies.vault, keychain: dependencies.keychain,
                                 sync: dependencies.sync, cloud: dependencies.cloud, repository: repository,
                                 extensionFolder: dependencies.extensionFolder)
        repository.bind(session) { [weak self, weak repository] in
            guard let self, let repository, self.repository === repository, self.codes.isActive else { return }
            self.codes.apply(repository.lastAccounts, failed: repository.undecryptableCount)
            self.publishExtensions()
        }
        codes.setActive(true)
        phase = .unlocked
        installLock()
        startTimer()
    }

    @discardableResult
    private func reload() async throws -> [AccountRecord]? {
        guard let repository else { throw AccountEditorError.locked }
        let operation = repository.generation
        let rows: [AccountRecord]?
        do {
            rows = try await repository.refresh()
        } catch {
            throw VaultUnlockError.needsRecovery
        }
        guard self.repository === repository, repository.generation == operation, codes.isActive else { return nil }
        codes.apply(repository.lastAccounts, failed: repository.undecryptableCount)
        publishExtensions()
        return rows
    }

    private func installLock() {
        lockController = LockController(
            clock: dependencies.clock,
            timeout: { UserDefaultsService.double(.lockTimeout) },
            platform: .current,
            biometricsEnabled: { UserDefaultsService.get(key: .storageLocalKeychainEnable) },
            reauthenticate: { [weak self] in await self?.reauthenticate() ?? false },
            onWipe: { [weak self] in self?.wipePlaintext() },
            onRestore: { [weak self] in self?.restorePlaintext() },
            onLock: { [weak self] in self?.lock() }
        )
    }

    private func reauthenticate() async -> Bool {
        do {
            guard let repository else { return false }
            let generation = repository.generation
            let epoch = authenticationEpoch
            let context = try await dependencies.biometrics.authenticatedContext()
            guard self.repository === repository, repository.generation == generation, authenticationEpoch == epoch else { return false }
            pendingAuthentication = context
            return true
        } catch {
            return false
        }
    }

    private func wipePlaintext() {
        timer?.invalidate()
        timer = nil
        codes.wipe()
        presentationGeneration = UUID()
        settings?.cloudPassword = ""
        dependencies.connection.cancelPendingConnection()
        repository?.suspendCrypto(retainFor: UserDefaultsService.double(.lockTimeout))
    }

    private func restorePlaintext() {
        if let context = pendingAuthentication {
            pendingAuthentication = nil
            defer { context.invalidate() }
            do { repository?.resume(try dependencies.vault.session(using: context)) }
            catch { lock(); return }
        }
        guard repository?.restoreAfterGrace() == true else { lock(); return }
        codes.setActive(true)
        Task { try? await reload() }
        dependencies.sync.pull()
        startTimer()
    }

    private func startTimer() {
        guard timer?.isValid != true else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.codes.rebuild()
                self?.lockController?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func publishExtensions() {
        let accounts = repository?.lastAccounts ?? []
        let names = UserDefaultsService.bool(.widgetNames)
        let autofill = UserDefaultsService.bool(.autofill)
        ExtensionBridge.writeWidget(codes: accounts, enabled: names, folder: dependencies.extensionFolder)
        let labels = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, (issuer: $0.issuer, name: $0.name)) })
        guard let records = try? autofill ? dependencies.storage.accounts() : [] else {
            recoverFromReadFailure()
            return
        }
        ExtensionBridge.writeAutofill(records: records, labels: labels, enabled: autofill, folder: dependencies.extensionFolder)
    }

    /// Preview and tests: a session that is already unwrapped.
    func installPreviewSession(_ session: VaultSession) {
        open(session)
    }
}

extension AppModel {
    static func preview() -> AppModel {
        let dependencies = Dependencies.preview()
        let app = AppModel(dependencies: dependencies)
        let dek = Data(repeating: 0x11, count: 32)
        let kek = Data(repeating: 0x22, count: 32)
        guard let wrapped = try? VaultHeader.makeWrappedDEK(dek, kek: kek),
              let check = try? VaultHeader.makeCheck(dek: dek) else { return app }
        let header = VaultHeader(iterations: VaultService.iterations, salt: Data(repeating: 1, count: 16),
                                 wrappedDEK: wrapped, legacyWrapped: nil, dekCheck: check)
        try? dependencies.storage.saveVaultHeader(header)
        app.installPreviewSession(VaultSession(dek: dek, legacyKey: nil, header: header))
        try? app.editor?.add(name: "Test 1", issuer: "TestIssuer 1", secret: "q4qghrcn2c42bgbz")
        try? app.editor?.add(name: "Test 2", issuer: "TestIssuer 2", secret: "q4qghrcn2c42bgbz")
        try? app.editor?.add(name: "Test 3", issuer: "TestIssuer 3", secret: "q4qghrcn2c42bgbz")
        return app
    }
}
