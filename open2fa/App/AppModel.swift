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
    func importService(merge: Bool) throws -> VaultImport {
        if merge, repository?.activeSession == nil { throw AccountEditorError.locked }
        return VaultImport(vault: dependencies.vault, repository: merge ? repository : nil)
    }

    func receiveBackup(_ url: URL) {
        guard url.isFileURL, url.pathExtension.lowercased() == "o2fa" else { return }
        pendingImportURL = url
    }

    var isVaultReady: Bool {
        phase == .unlocked && codes.isActive && codes.hasLoadedSnapshot
    }

    var canPresentBackup: Bool {
        pendingImportURL != nil && (phase == .onboarding || isVaultReady)
    }
    var cloudConnectionMessage: String?
    var vaultNotice: String?

    private(set) var presentationGeneration = UUID()
    private var session: VaultSession? { repository?.activeSession }
    private var repository: AccountRepository?
    private var lockController: LockController?
    private var reauthentication: VaultReauthentication?
    private var timer: Timer?

    init(dependencies: Dependencies) {
        self.dependencies = dependencies
        self.codes = CodesListModel(clock: dependencies.clock)
        phase = Self.initialPhase(for: dependencies.vault.state())
        dependencies.sync.openSession = { [weak self] in
            guard let self, phase == .unlocked, codes.isActive else { return nil }
            return session
        }
    }

    private static func initialPhase(for state: VaultState) -> Phase {
        if case .uninitialized = state { return .onboarding }
        return .locked
    }

    func retryStartup() {
        guard phase != .unlocked else { return }
        dependencies.bootstrap()
        phase = Self.initialPhase(for: dependencies.vault.state())
    }

    /// Count of live encrypted accounts without decrypting the vault.
    func lockedAccountCount() -> Int {
        (try? dependencies.storage.liveAccountCount()) ?? 0
    }

    struct UnlockAttempt: Equatable {
        fileprivate let id = UUID()
        fileprivate let generation: UUID
    }

    private var scene: ScenePhaseShim = .active
    var isSceneActive: Bool { scene == .active }
    @ObservationIgnored private(set) var biometricPrompt: LAContext.BiometricType?
    @ObservationIgnored private var secretPrompt: UUID?
    private var pendingUnlock: UnlockAttempt?
    private var activation: CheckedContinuation<Void, Never>?
    var waitingForActivation: Bool { activation != nil }

    private func revokeUnlock() {
        if pendingUnlock != nil { dependencies.connection.cancelPendingConnection() }
        pendingUnlock = nil
        secretPrompt = nil
        resumeWaiter()
    }

    private func resumeWaiter() {
        let waiter = activation
        activation = nil
        waiter?.resume()
    }

    func beginUnlock() -> UnlockAttempt {
        revokeUnlock()
        let attempt = UnlockAttempt(generation: presentationGeneration)
        if scene != .background { pendingUnlock = attempt }
        return attempt
    }

    func checkUnlock(_ attempt: UnlockAttempt) throws {
        guard pendingUnlock == attempt, attempt.generation == presentationGeneration,
              scene != .background, !Task.isCancelled else {
            // Creation may have crossed the durable commit before the scene disappeared.
            if repository == nil { phase = Self.initialPhase(for: dependencies.vault.state()) }
            throw AccountEditorError.locked
        }
    }

    func unlock(password: String, saveKey: Bool, enforcePolicy: Bool, withoutCloud: Bool = false,
                attempt supplied: UnlockAttempt? = nil) async throws {
        let attempt = supplied ?? beginUnlock()
        try checkUnlock(attempt)
        let opened = try await dependencies.vault.openWithPassword(password: password, saveKey: saveKey, enforcePolicy: enforcePolicy,
                                                                   withoutCloud: withoutCloud)
        try await finishUnlock(opened.session, attempt: attempt)
        vaultNotice = opened.quickUnlock.warning
        resumeCloudIfEnabled(password: password)
    }

    func unlockWithBiometrics(attempt supplied: UnlockAttempt? = nil) async throws {
        let attempt = supplied ?? beginUnlock()
        try checkUnlock(attempt)
        biometricPrompt = LAContext.BiometricType(biometryType: dependencies.biometrics.biometryType)
        defer { biometricPrompt = nil }
        let session = try await dependencies.vault.unlockWithBiometrics()
        try await finishUnlock(session, attempt: attempt)
        resumeCloudIfEnabled(password: nil)
    }

    var canUseBiometricsForSecret: Bool {
        dependencies.preferences.get(key: .storageLocalKeychainEnable) &&
        dependencies.preferences.get(key: .biometricKeyStored) &&
        dependencies.biometrics.biometryType != .none
    }

    func authorizeSecretWithBiometrics(id: String) async throws -> SettingsModel.SecretAuthorization {
        guard scene == .active, codes.isActive, let settings, canUseBiometricsForSecret,
              secretPrompt == nil else { throw AccountEditorError.locked }
        let prompt = UUID()
        secretPrompt = prompt
        defer { if secretPrompt == prompt { secretPrompt = nil } }
        // LocalAuthentication may complete before the system hands the scene back.
        // Wait for that handoff on both success and cancellation (password fallback).
        let result: Result<SettingsModel.SecretAuthorization, Error>
        do {
            result = .success(try await settings.authorizeSecret(id: id, biometrics: dependencies.biometrics))
        } catch { result = .failure(error) }
        while scene == .inactive, secretPrompt == prompt {
            guard activation == nil else { throw AccountEditorError.locked }
            await withCheckedContinuation { activation = $0 }
        }
        guard secretPrompt == prompt, self.settings === settings, scene == .active,
              codes.isActive, !Task.isCancelled else { throw AccountEditorError.locked }
        return try result.get()
    }

    private func resumeCloudIfEnabled(password: String?) {
        guard dependencies.preferences.get(key: .cloudSync), let repository,
              (try? dependencies.storage.cloudReplacement()) == nil else { return }
        let operation = repository.generation
        Task {
            guard self.repository === repository, repository.generation == operation else { return }
            do {
                guard let binding = try dependencies.storage.cloudBinding() else {
                    dependencies.preferences.set(true, forKey: .cloudReconnect)
                    dependencies.preferences.set(false, forKey: .cloudSync)
                    settings?.refreshCloudState()
                    cloudConnectionMessage = L10n.Cloud.reconnectHint
                    return
                }
                let account = try await dependencies.cloud.accountIdentifier()
                guard self.repository === repository, repository.generation == operation, repository.activeSession != nil else { return }
                guard account == binding.accountID else {
                    dependencies.sync.accountDidChange()
                    return
                }
                try await connectCloud(password: password, account: binding.accountID, allowClaim: false)
            } catch VaultUnlockError.headerConflict {
                guard self.repository === repository, repository.generation == operation else { return }
                dependencies.sync.connectionFailed(VaultUnlockError.headerConflict)
                cloudConnectionMessage = VaultUnlockError.headerConflict.userFacingMessage
            } catch {
                guard self.repository === repository, repository.generation == operation else { return }
                // Local unlock stays available offline. A later connection retries verification.
                dependencies.sync.connectionFailed(error)
            }
        }
    }

    func finishUnlock(_ session: VaultSession, attempt: UnlockAttempt) async throws {
        try checkUnlock(attempt)
        while scene == .inactive {
            guard activation == nil else { throw AccountEditorError.locked }
            await withTaskCancellationHandler {
                await withCheckedContinuation { activation = $0 }
            } onCancel: {
                Task { @MainActor in
                    guard self.pendingUnlock == attempt else { return }
                    self.revokeUnlock()
                }
            }
            try checkUnlock(attempt)
        }
        guard scene == .active else { throw AccountEditorError.locked }
        pendingUnlock = nil
        let owner = open(session)
        let epoch = owner.generation
        do {
            let replacement = try dependencies.storage.cloudReplacement()
            // The local unlock never waits for a network round trip. Only a verified
            // connection may release packets received while the vault was closed.
            _ = try dependencies.storage.cloudBinding()
            let verifiedRows = try await reload()
            guard repository === owner, owner.generation == epoch, owner.activeSession != nil else { throw AccountEditorError.locked }
            if let verifiedRows {
                // A changed snapshot or a filesystem error leaves cleanup pending.
                try? dependencies.storage.deleteLegacyFileIfPending(verifiedLiveRows: verifiedRows, header: session.header)
            }
            if replacement != nil {
                Task {
                    guard repository === owner, owner.generation == epoch else { return }
                    do { try await dependencies.sync.replacement.resume(session: try owner.currentSession()) }
                    catch {
                        guard repository === owner, owner.generation == epoch else { return }
                        cloudConnectionMessage = error.localizedDescription
                    }
                }
            }
        } catch AccountEditorError.locked {
            throw AccountEditorError.locked
        } catch {
            if repository === owner, owner.generation == epoch { recoverFromReadFailure() }
            throw VaultUnlockError.needsRecovery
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
        dependencies.preferences.set(true, forKey: .cloudSync)
        await dependencies.sync.startVerified(pull: true)
    }

    private func recoverFromReadFailure() {
        dependencies.sync.stop()
        lock()
    }

    func lock() {
        revokeUnlock()
        presentationGeneration = UUID()
        dependencies.connection.cancelPendingConnection()
        timer?.invalidate()
        timer = nil
        lockController = nil
        reauthentication?.invalidate()
        reauthentication = nil
        repository?.close()
        repository = nil
        editor = nil
        vaultNotice = nil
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
        scene = shim
        // The window's opaque privacy shield still covers the system prompt. Only
        // defer this temporary loss of focus. A background transition always wipes.
        if shim == .inactive, secretPrompt != nil { return }
        if shim == .active { resumeWaiter() }
        if shim == .background {
            revokeUnlock()
            reauthentication?.invalidate()
            if lockController == nil { presentationGeneration = UUID() }
        }
        lockController?.scenePhaseChanged(shim)
    }

    func importAccounts(_ accounts: [AccountData]) throws {
        guard let editor else { throw AccountEditorError.locked }
        let preview = try editor.previewImport(accounts)
        try editor.commitImport(preview)
    }

    @discardableResult
    private func open(_ session: VaultSession) -> AccountRepository {
        presentationGeneration = UUID()
        repository?.close()
        codes.wipe()
        let repository = AccountRepository(storage: dependencies.storage,
                                           afterDecryption: dependencies.afterAccountDecryption,
                                           onReadFailure: { [weak self] in
            self?.recoverFromReadFailure()
        })
        self.repository = repository
        reauthentication?.invalidate()
        reauthentication = VaultReauthentication(vault: dependencies.vault, repository: repository, biometrics: dependencies.biometrics)
        let editor = AccountEditorModel(repository: repository, codes: codes)
        self.editor = editor
        settings = SettingsModel(vault: dependencies.vault, keychain: dependencies.keychain,
                                 sync: dependencies.sync, cloud: dependencies.cloud, repository: repository,
                                 extensionFolder: dependencies.extensionFolder)
        repository.bind(session) { [weak self, weak repository] in
            guard let self, let repository, self.repository === repository, self.codes.isActive else { return }
            self.codes.apply(repository)
        }
        codes.setActive(true)
        phase = .unlocked
        installLock()
        startTimer()
        return repository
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
        // A refresh already in flight will publish its own snapshot. An empty
        // cache before that point says nothing about the contents of the vault.
        guard self.repository === repository, repository.generation == operation, codes.isActive,
              repository.hasFullSnapshot else { return nil }
        codes.apply(repository)
        return rows
    }

    private func installLock() {
        lockController = LockController(
            clock: dependencies.clock,
            timeout: { [dependencies] in dependencies.preferences.double(.lockTimeout) },
            platform: .current,
            biometricsEnabled: { [dependencies] in dependencies.preferences.get(key: .storageLocalKeychainEnable) },
            reauthenticate: { [weak self] in
                guard let self, let reauthentication else { return false }
                biometricPrompt = LAContext.BiometricType(biometryType: dependencies.biometrics.biometryType)
                defer { biometricPrompt = nil }
                return await reauthentication.authenticate()
            },
            onWipe: { [weak self] in self?.wipePlaintext() },
            onRestore: { [weak self] in self?.restorePlaintext() },
            onLock: { [weak self] in self?.lock() }
        )
    }

    private func wipePlaintext() {
        timer?.invalidate()
        timer = nil
        codes.wipe()
        presentationGeneration = UUID()
        settings?.cloudPassword = ""
        dependencies.connection.cancelPendingConnection()
        repository?.suspendCrypto(retainFor: lockController?.remainingGrace ?? 0)
    }

    private func restorePlaintext() {
        guard reauthentication?.restore() == true else { lock(); return }
        codes.setActive(true)
        guard let owner = repository else { lock(); return }
        let epoch = owner.generation
        Task {
            // Use the same order as a fresh unlock. Offline or slow iCloud
            // verification must not hide an already accessible local vault.
            guard self.repository === owner, owner.generation == epoch, owner.activeSession != nil, codes.isActive else { return }
            do { try await reload() }
            catch {
                if self.repository === owner, owner.generation == epoch { recoverFromReadFailure() }
                return
            }
            guard self.repository === owner, owner.generation == epoch, owner.activeSession != nil,
                  codes.isActive, dependencies.preferences.get(key: .cloudSync) else { return }
            await dependencies.sync.startVerified(pull: true)
        }
        startTimer()
    }

    private func startTimer() {
        guard timer?.isValid != true else { return }
        // Keep the existing four checks per second, including one at the instant
        // the countdown rolls over, regardless of when the user unlocked.
        let interval: TimeInterval = 0.25
        let first = Date(timeIntervalSince1970: ceil(Date.now.timeIntervalSince1970 / interval) * interval)
        let timer = Timer(fire: first, interval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.settings?.refreshBackupDeadline()
                self?.codes.rebuild()
                self?.lockController?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Preview and tests: a session that is already unwrapped.
    func installPreviewSession(_ session: VaultSession) {
        revokeUnlock()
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
