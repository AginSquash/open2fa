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
    @Published private(set) var timeRemaning: Int = 0
    @Published var isActive: Bool = false
    @Published private(set) var progress: CGFloat = 1.0

    private var accountsData = [AccountData]()
    private var session: VaultSession?

    private var storage: StorageService
    var notificationToken: NotificationToken?
    
    private var cryptoModule: CryptoService?
    
    private var willResignActiveDate = Date()
    var viewDismissalModePublisher = PassthroughSubject<Bool, Never>()
    private var shouldPopView = false {
        didSet {
            if shouldPopView {
                free()
            }
            viewDismissalModePublisher.send(shouldPopView)
        }
    }
    
    private var timer: Timer?
    
    @objc func updateTime() {
        timeRemaning -= 1
        
        if timeRemaning <= 0 {
            timeRemaning = 30
            self.codes = self.getOTPList()
        }
        progress = CGFloat( Double(timeRemaning) / 30 )
    }
    
    func getOTPList() -> [AccountCurrentCode] {
        var accountsCurrentCode: [AccountCurrentCode] = []
        for account in accountsData {
            guard let totp = TOTP(secret: account.secret),
                  let currentCode = totp.generate(time: Date()) else { continue }
            let newACC = AccountCurrentCode(account, currentCode: currentCode)
            accountsCurrentCode.append(newACC)
        }
        return accountsCurrentCode
    }
    
    func addAccount(name: String, issuer: String, secret: String) -> String? {
        guard let cryptoModule else { return "Locked" }
        guard let baase32Decoded = secret.base32DecodedData,
              let totp = TOTP(secret: baase32Decoded),
              let _ = totp.generate(time: Date()) else { return "Incorrect secret" }
        
        let newAccount = AccountData(name: name, issuer: issuer, secret: baase32Decoded)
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
        let date = Date()
        let df = DateFormatter()
        df.dateFormat = "ss"
        let time = Int(df.string(from: date))!
        
        self.timeRemaning = (time > 30) ? 60 - time : 30 - time
        self.progress = CGFloat( Double(timeRemaning) / 30 )
        let delegate = UIApplication.shared.delegate as? AppDelegate
        delegate?.syncEngine?.pull()
        self.updateAccounts()
    }
    
    func setObservers() {
        NotificationCenter.default.addObserver(self,
            selector: #selector(willResignActiveNotification),
            name: UIApplication.willResignActiveNotification,
            object: nil)
        
        NotificationCenter.default.addObserver(self,
            selector: #selector(didBecomeActiveNotification),
            name: UIApplication.didBecomeActiveNotification,
            object: nil)
    }
    
    @objc func willResignActiveNotification() {
        self.isActive = false
        self.willResignActiveDate = Date()
        self.timer?.invalidate()
        self.timer = nil
        wipePlaintext()
    }
    
    @objc func didBecomeActiveNotification() {
        Task { @MainActor in
            await checkShouldPopView()
            guard self.isActive, self.session != nil else { return }
            self.restoreCryptoModule()
            self.syncTimer()
            self.initTimer()
        }
    }
    
    private func initTimer() {
        guard self.timer?.isValid != true else { return }
        self.timer = Timer.scheduledTimer(timeInterval: 1.0, target: self, selector: #selector(updateTime), userInfo: nil, repeats: true)
    }
    
    private func checkShouldPopView() async {
        let lockTimeout = UserDefaults.standard.double(forKey: AppSettings.SettingsKeys.lockTimeout.rawValue)
        let deadline = willResignActiveDate.addingTimeInterval(lockTimeout)
        if Date() <= deadline {
            self.isActive = true
            return
        }
        guard UserDefaultsService.get(key: .storageLocalKeychainEnable) else {
            self.shouldPopView = true
            return
        }
        do {
            let context = try await BiometricAuthService.authenticatedContext()
            self.session = try VaultService.session(using: context)
            cryptoModule?.wipe()
            cryptoModule = nil
            self.isActive = true
        } catch {
            self.shouldPopView = true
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
