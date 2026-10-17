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
import RealmSwift
import SwiftOTP
import Combine
import UIKit

@MainActor
class Core2FA_ViewModel: ObservableObject {
    
    @Published private(set) var codes: [AccountCurrentCode] = []
    @Published var isActive: Bool = false

    private var accountsData = [AccountData]()
    private var session: VaultSession?

    private var storage: StorageService
    var notificationToken: NotificationToken?
    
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
        return accountsData.compactMap { account in
            account.code(at: now).map { AccountCurrentCode(account, currentCode: $0) }
        }
    }
    
    func addAccount(name: String, issuer: String, secret: String, digits: Int = 6, period: Int = 30, algorithm: OTPHashAlgorithm = .sha1) -> String? {
        guard let cryptoModule else { return "Locked" }
        guard let decoded = secret.base32DecodedData else { return "Incorrect secret" }

        let newAccount = AccountData(name: name, issuer: issuer, secret: decoded, digits: digits, period: period, algorithm: algorithm)
        guard newAccount.code(at: Date()) != nil else { return "Incorrect secret" }
        let accountObject = AccountObject(newAccount, cm: cryptoModule)
        guard accountObject.account_data != nil else { return "Cannot encrypt" }
        try? storage.saveOrUpdateObject(object: accountObject)
        
        self.accountsData.append(newAccount)
        self.codes = getOTPList()
        
        return nil
    }
    
    func updateAccounts() {
        guard let cryptoModule else { return }
        let data = storage.fetch(by: AccountObject.self).filter { !$0.isDeleted }
        self.accountsData = data.compactMap { AccountData($0, cm: cryptoModule) }.sorted()
        self.codes = getOTPList()
        upgradeLegacyRecords(data, crypto: cryptoModule)
    }

    /// Records written by an old client after the vault was upgraded are still v1: re-encrypt them.
    private func upgradeLegacyRecords(_ objects: [AccountObject], crypto: CryptoService) {
        let stale = objects.filter { $0.cipherVersion < KDFParams.current.cipherVersion && $0.account_data?.isEmpty == false }
        guard !stale.isEmpty else { return }
        let updates = stale.compactMap { object -> AccountBlobUpdate? in
            guard let account = AccountData(object, cm: crypto) else { return nil }
            return try? VaultService.reencrypted(account, crypto: crypto)
        }
        try? storage.applyUpdates(updates)
    }
    
    func editAccount(serviceID: String, newName: String, newIssuer: String) -> String? {
        guard let cryptoModule else { return "Locked" }
        guard let index = self.accountsData.firstIndex(where: { $0.id == serviceID }) else { return nil }
        accountsData[index].name = newName
        accountsData[index].issuer = newIssuer
        accountsData[index].modified_date = Date()
        
        let accountObject = AccountObject(accountsData[index], cm: cryptoModule)
        guard accountObject.account_data != nil else { return "Cannot encrypt" }
        try? storage.saveOrUpdateObject(object: accountObject)
        
        self.codes = getOTPList()
        return nil
    }
    
    func deleteService(uuid: String) {
        try? storage.deleteObjectWithId(type: AccountObject.self, id: uuid)
        accountsData.removeAll { $0.id == uuid }
        withAnimation {
            self.codes.removeAll(where: { $0.id == uuid } )
        }
    }

    func accountForExport(id: String) -> AccountData? {
        guard let cryptoModule,
              let object = storage.account(id: id),
              !object.isDeleted else { return nil }
        return AccountData(object, cm: cryptoModule)
    }
    
    func importFromGAuth(gauthString: String) -> Int {
     guard let decryprtedGAuth = GAuthDecryptFrom(string: gauthString) else {
            return 0
        }
        
        var count = 0
        for decrypted in decryprtedGAuth {
            if decrypted.type == .hotp { continue }
            
            _ = self.addAccount(name: decrypted.name, issuer: decrypted.issuer, secret: decrypted.secret)
            count += 1
        }
        
        return count
    }

    func importAccounts(accounts: [AccountData]) throws {
        guard let cryptoModule else { throw VaultUnlockError.cryptoFailure }
        let accountObjects = accounts.map { AccountObject($0, cm: cryptoModule) }
        guard accountObjects.allSatisfy({ $0.account_data != nil }) else { throw VaultUnlockError.cryptoFailure }
        try storage.saveOrUpdateAllObjects(objects: accountObjects)
        updateAccounts()
    }

    func verifyPassword(_ password: String) async -> Bool {
        guard let session else { return false }
        return await VaultService.verifyPassword(password, session: session)
    }

    func enrollBiometricKey() throws {
        guard let session else { throw VaultUnlockError.keyNotSaved }
        try KeychainService.shared.setKey(session.dek)
    }

    func changePassword(current: String, newPassword: String) async throws {
        guard let session else { throw VaultUnlockError.cryptoFailure }
        self.session = try await VaultService.changePassword(current: current, newPassword: newPassword, session: session)
    }

    /// Encrypted backup of every live account, under a fresh key derived from `password`.
    func exportBackup(password: String) async throws -> (file: AccountsFileStruct, count: Int) {
        guard await verifyPassword(password) else { throw VaultUnlockError.wrongPassword }
        guard let cryptoModule else { throw VaultUnlockError.cryptoFailure }
        let live = storage.fetch(by: AccountObject.self).filter { !$0.isDeleted && $0.account_data?.isEmpty == false }
        let accounts = live.compactMap { AccountData($0, cm: cryptoModule) }
        guard accounts.count == live.count else { throw VaultUnlockError.incompleteVault }
        return (try await VaultService.sealBackup(accounts: accounts, password: password), accounts.count)
    }

    private init(session: VaultSession, storage: StorageService = .shared, attachLifecycle: Bool) {
        self.session = session
        self.cryptoModule = CryptoService(key: session.dek, legacyKey: session.legacyKey)
        self.storage = storage

        guard attachLifecycle else { return }
        self.initTimer()
        self.setObservers()
        self.notificationToken = storage.realm?.observe { [weak self] _, _ in
            self?.updateAccounts()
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
        self.notificationToken?.invalidate()
        self.notificationToken = nil
        NotificationCenter.default.removeObserver(self)
        wipeSession()
        _debugPrint("core free")
    }
    
    deinit {
        self.notificationToken?.invalidate()
        NotificationCenter.default.removeObserver(self)
        _debugPrint("DEINT")
    }
    
    func syncTimer() {
        let delegate = UIApplication.shared.delegate as? AppDelegate
        delegate?.syncEngine?.pull()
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
        cryptoModule?.wipe()
        cryptoModule = nil
    }

    private func wipeSession() {
        wipePlaintext()
        session = nil
        isActive = false
    }

    private func restoreCryptoModule() {
        guard cryptoModule == nil, let session else { return }
        cryptoModule = CryptoService(key: session.dek, legacyKey: session.legacyKey)
    }
}

extension Core2FA_ViewModel {
    static func unlock(password: String, saveKey: Bool, enforcePolicy: Bool) async throws -> Core2FA_ViewModel {
        let session = try await VaultService.unlock(password: password, saveKey: saveKey, enforcePolicy: enforcePolicy)
        let core = Core2FA_ViewModel(session: session, attachLifecycle: true)
        core.isActive = true
        return core
    }

    static func unlockWithBiometrics() async throws -> Core2FA_ViewModel {
        let session = try await VaultService.unlockWithBiometrics()
        let core = Core2FA_ViewModel(session: session, attachLifecycle: true)
        core.isActive = true
        return core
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
