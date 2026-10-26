//
//  Core2FA_ViewModel.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 05.06.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import Foundation
import SwiftUI
import GAuthDecrypt
import CloudKit
import Combine
import UIKit

@MainActor
class Core2FA_ViewModel: ObservableObject {
    
    @Published private(set) var codes: [AccountCurrentCode] = []
    /// Live ciphertext that did not decrypt. Never deleted or rewritten automatically.
    @Published private(set) var undecryptableCount: Int = 0
    @Published var isActive: Bool = false

    private var accountsData = [AccountData]()
    private var session: VaultSession?

    private var repository: AccountRepository
    private var cryptoModule: CryptoService?
    
    private var willResignActiveDate = Date()
    private var isInForeground = true
    /// Emits once when the session ends (timeout, failed re-auth, manual lock).
    let lockRequested = PassthroughSubject<Void, Never>()
    private var isLocked = false {
        didSet {
            guard isLocked, !oldValue else { return }
            free()
            lockRequested.send()
        }
    }
    
    private var timer: Timer?

    /// Wall-clock driven: codes are rebuilt when an account's time step changes, never counted down.
    @objc private func tick() {
        let now = Date()
        if codes.contains(where: { $0.counter != Int(now.timeIntervalSince1970) / max($0.period, 1) }) {
            codes = getOTPList()
        }
        #if targetEnvironment(macCatalyst)
        // Another app in front must not keep the vault open forever.
        if !isInForeground, now > willResignActiveDate.addingTimeInterval(Self.lockTimeout) {
            lock()
        }
        #endif
    }

    private static var lockTimeout: TimeInterval {
        UserDefaults.standard.double(forKey: AppSettings.SettingsKeys.lockTimeout.rawValue)
    }

    func lock() {
        isLocked = true
    }
    
    func getOTPList() -> [AccountCurrentCode] {
        let now = Date()
        return accountsData.map { account in
            AccountCurrentCode(account, currentCode: account.code(at: now))
        }
    }
    
    func addAccount(name: String, issuer: String, secret: String, digits: Int = 6, period: Int = 30, algorithm: OTPHashAlgorithm = .sha1) -> String? {
        guard cryptoModule != nil else { return "Locked" }
        guard let decoded = secret.base32DecodedData else { return "Incorrect secret" }

        let newAccount = AccountData(name: name, issuer: issuer, secret: decoded, digits: digits, period: period, algorithm: algorithm)
        guard newAccount.code(at: Date()) != nil else { return "Incorrect secret" }
        do {
            try repository.add(newAccount)
        } catch {
            return "Cannot encrypt"
        }

        self.accountsData.append(newAccount)
        self.codes = getOTPList()
        return nil
    }

    func updateAccounts() {
        Task { await reloadAccounts() }
    }

    func reloadAccounts() async {
        guard cryptoModule != nil else { return }
        await repository.refresh()
        applyRepositorySnapshot()
    }

    private func applyRepositorySnapshot() {
        accountsData = repository.lastAccounts
        undecryptableCount = repository.undecryptableCount
        codes = getOTPList()
    }
    
    func editAccount(serviceID: String, newName: String, newIssuer: String) -> String? {
        guard cryptoModule != nil else { return "Locked" }
        guard let index = self.accountsData.firstIndex(where: { $0.id == serviceID }) else { return nil }
        accountsData[index].name = newName
        accountsData[index].issuer = newIssuer
        accountsData[index].modified_date = Date()
        do {
            try repository.update(accountsData[index])
        } catch {
            return "Cannot encrypt"
        }
        self.codes = getOTPList()
        return nil
    }
    
    func deleteService(uuid: String) {
        try? repository.delete(id: uuid)
        accountsData.removeAll { $0.id == uuid }
        withAnimation {
            self.codes.removeAll(where: { $0.id == uuid } )
        }
    }

    func accountForExport(id: String) -> AccountData? {
        guard cryptoModule != nil else { return nil }
        return repository.account(id: id)
    }
    
    func importFromGAuth(gauthString: String) -> GAuthImportResult {
        guard let decryptedAccounts = GAuthDecryptFrom(string: gauthString) else {
            return GAuthImportResult(imported: 0, skippedHOTP: 0, failed: 1)
        }

        var result = GAuthImportResult(imported: 0, skippedHOTP: 0, failed: 0)
        for decrypted in decryptedAccounts {
            if decrypted.type == .hotp {
                result.skippedHOTP += 1
                continue
            }
            guard decrypted.type == .totp else {
                result.failed += 1
                continue
            }
            let algorithm: OTPHashAlgorithm
            switch decrypted.algorithm {
            case .sha1, .unspecified:
                algorithm = .sha1
            case .sha256:
                algorithm = .sha256
            case .sha512:
                algorithm = .sha512
            case .md5:
                result.failed += 1
                continue
            }
            let error = addAccount(
                name: decrypted.name,
                issuer: decrypted.issuer,
                secret: decrypted.secret,
                digits: Self.googleDigitCount(decrypted.digitsRawValue),
                algorithm: algorithm
            )
            if error == nil {
                result.imported += 1
            } else {
                result.failed += 1
            }
        }
        return result
    }

    /// Google's migration payload stores DigitCount (0 unspecified, 1 = six, 2 = eight), not the digit width.
    private static func googleDigitCount(_ raw: Int) -> Int {
        switch raw {
        case 2: return 8
        case 6, 7, 8: return raw
        default: return 6
        }
    }

    func importAccounts(accounts: [AccountData]) throws {
        guard cryptoModule != nil else { throw VaultUnlockError.cryptoFailure }
        try repository.importAll(accounts)
        awaitReload()
    }

    func verifyPassword(_ password: String) async -> Bool {
        guard let session else { return false }
        return await VaultService.verifyPassword(password, session: session)
    }

    func enrollBiometricKey() throws {
        guard let session else { throw VaultUnlockError.keyNotSaved }
        try KeychainService.shared.setKey(session.dek)
    }

    /// True when the iCloud header wraps this session's DEK. A mismatch is a different vault.
    func vaultHeaderMatches(_ header: VaultHeader) -> Bool {
        guard let dek = session?.dek else { return false }
        return header.dekMatches(dek)
    }

    var localHeaderRevision: Int { session?.header.revision ?? 0 }

    /// Adopts a newer cloud header that wraps the current DEK. `cloudSync` must already be true.
    func adoptNewerCloudHeader() async {
        guard let session else { return }
        if let header = await VaultService.refreshHeaderFromCloud(session: session) {
            self.session?.header = header
        }
    }

    /// Publishes a locally newer wrap of the same DEK (password changed while sync was off).
    func pushLocalHeaderIfNewer(than remoteRevision: Int) async throws {
        guard let session, session.header.revision > remoteRevision else { return }
        try await CloudKitService.pushVaultHeader(session.header)
    }

    func changePassword(current: String, newPassword: String) async throws {
        guard let session else { throw VaultUnlockError.cryptoFailure }
        self.session = try await VaultService.changePassword(current: current, newPassword: newPassword, session: session)
    }

    /// Encrypted backup of every live account, under a fresh key derived from `password`.
    func exportBackup(password: String) async throws -> (file: AccountsFileStruct, count: Int) {
        guard await verifyPassword(password) else { throw VaultUnlockError.wrongPassword }
        guard cryptoModule != nil else { throw VaultUnlockError.cryptoFailure }
        let accounts = try await repository.liveAccounts()
        return (try await VaultService.sealBackup(accounts: accounts, password: password), accounts.count)
    }

    private init(session: VaultSession, storage: StorageService = .shared, attachLifecycle: Bool) {
        self.session = session
        self.cryptoModule = CryptoService(key: session.dek, legacyKey: session.legacyKey)
        self.repository = AccountRepository(storage: storage)

        guard attachLifecycle else { return }
        self.initTimer()
        self.setObservers()
        self.repository.bind(session) { [weak self] in
            self?.applyRepositorySnapshot()
        }
        Task { [weak self] in
            guard let self, let session = self.session else { return }
            if let header = await VaultService.refreshHeaderFromCloud(session: session) {
                self.session?.header = header
            }
        }
    }

    private func free() {
        self.timer?.invalidate()
        self.timer = nil
        self.repository.close()
        NotificationCenter.default.removeObserver(self)
        wipeSession()
        _debugPrint("core free")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
        _debugPrint("DEINT")
    }
    
    func syncTimer() {
        SyncCoordinator.shared.pull()
        self.updateAccounts()
    }
    
    func setObservers() {
        let center = NotificationCenter.default
        #if targetEnvironment(macCatalyst)
        // Focus moving to another app is not a reason to hide codes: the user is usually typing one.
        // Hide when the window is minimised/hidden, and lock after the timeout (see `tick`).
        center.addObserver(self, selector: #selector(didResignFocus), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(willResignActiveNotification), name: UIScene.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(didBecomeActiveNotification), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(didBecomeActiveNotification), name: UIScene.willEnterForegroundNotification, object: nil)
        #else
        center.addObserver(self, selector: #selector(willResignActiveNotification), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(didBecomeActiveNotification), name: UIApplication.didBecomeActiveNotification, object: nil)
        #endif
    }

    @objc private func didResignFocus() {
        willResignActiveDate = Date()
        isInForeground = false
    }
    
    @objc func willResignActiveNotification() {
        self.isActive = false
        self.isInForeground = false
        self.willResignActiveDate = Date()
        self.timer?.invalidate()
        self.timer = nil
        wipePlaintext()
    }
    
    @objc func didBecomeActiveNotification() {
        isInForeground = true
        Task { @MainActor in
            await checkShouldPopView()
            guard self.isActive, self.session != nil, !self.isLocked else { return }
            self.restoreCryptoModule()
            self.syncTimer()
            self.initTimer()
        }
    }
    
    private func initTimer() {
        guard self.timer?.isValid != true else { return }
        self.timer = Timer.scheduledTimer(timeInterval: 0.25, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
    }
    
    private func checkShouldPopView() async {
        let deadline = willResignActiveDate.addingTimeInterval(Self.lockTimeout)
        if Date() <= deadline {
            self.isActive = true
            return
        }
        guard UserDefaultsService.get(key: .storageLocalKeychainEnable) else {
            self.isLocked = true
            return
        }
        do {
            let context = try await BiometricAuthService.authenticatedContext()
            self.session = try VaultService.session(using: context)
            cryptoModule?.wipe()
            cryptoModule = nil
            self.isActive = true
        } catch {
            self.isLocked = true
        }
    }

    private func wipePlaintext() {
        accountsData.removeAll()
        codes.removeAll()
        undecryptableCount = 0
        cryptoModule?.wipe()
        cryptoModule = nil
        repository.suspendCrypto()
    }

    private func wipeSession() {
        wipePlaintext()
        session = nil
        isActive = false
    }

    private func restoreCryptoModule() {
        guard cryptoModule == nil, let session else { return }
        cryptoModule = CryptoService(key: session.dek, legacyKey: session.legacyKey)
        repository.resume(session)
    }

    private func awaitReload() {
        Task { await reloadAccounts() }
    }
}

extension Core2FA_ViewModel {
    static func unlock(password: String, saveKey: Bool, enforcePolicy: Bool) async throws -> Core2FA_ViewModel {
        let session = try await VaultService.unlock(password: password, saveKey: saveKey, enforcePolicy: enforcePolicy)
        let core = Core2FA_ViewModel(session: session, storage: VaultService.storage, attachLifecycle: true)
        core.isActive = true
        await core.reloadAccounts()
        return core
    }

    static func unlockWithBiometrics() async throws -> Core2FA_ViewModel {
        let session = try await VaultService.unlockWithBiometrics()
        let core = Core2FA_ViewModel(session: session, storage: VaultService.storage, attachLifecycle: true)
        core.isActive = true
        await core.reloadAccounts()
        return core
    }
}

struct GAuthImportResult: Equatable {
    var imported: Int
    var skippedHOTP: Int
    var failed: Int

    var summary: String {
        var lines = [String(format: NSLocalizedString("Imported %d accounts", comment: ""), imported)]
        if skippedHOTP > 0 {
            lines.append(String(format: NSLocalizedString("Skipped %d HOTP accounts", comment: ""), skippedHOTP))
        }
        if failed > 0 {
            lines.append(String(format: NSLocalizedString("Failed to import %d accounts", comment: ""), failed))
        }
        return lines.joined(separator: "\n")
    }
}

extension Core2FA_ViewModel {
    static var TestModel: Core2FA_ViewModel {
        let dek = Data(repeating: 0x11, count: 32)
        let header = VaultHeader(iterations: VaultService.iterations, salt: Data(repeating: 1, count: 16),
                                 wrappedDEK: Data(), legacyWrapped: nil, dekCheck: Data())
        let core = Core2FA_ViewModel(
            session: VaultSession(dek: dek, legacyKey: nil, header: header),
            storage: StorageService(inMemory: true),
            attachLifecycle: true
        )
        core.isActive = true
        _ = core.addAccount(name: "Test 1", issuer: "TestIssuer 1", secret: "q4qghrcn2c42bgbz")
        _ = core.addAccount(name: "Test 2", issuer: "TestIssuer 2", secret: "q4qghrcn2c42bgbz")
        _ = core.addAccount(name: "Test 3", issuer: "TestIssuer 3", secret: "q4qghrcn2c42bgbz")
        return core
    }
}
