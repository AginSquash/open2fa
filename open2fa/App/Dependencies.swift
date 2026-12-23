import Foundation

@MainActor
final class Dependencies {
    let vault: VaultService
    let storage: VaultStore
    let keychain: KeychainService
    let sync: SyncCoordinator
    var connection: CloudConnection { sync.connection }
    var preferences: UserDefaultsService { storage.preferences }
    private var started = false
    let clock: any AppClock
    let cloud: any CloudGateway
    let biometrics: any BiometricAuthenticating
    let extensionFolder: URL
    var afterAccountDecryption: @MainActor () async -> Void = {}

    init(vault: VaultService, storage: VaultStore, keychain: KeychainService, sync: SyncCoordinator, clock: any AppClock, cloud: any CloudGateway, biometrics: any BiometricAuthenticating, extensionFolder: URL) {
        self.vault = vault
        self.storage = storage
        self.keychain = keychain
        self.sync = sync
        self.clock = clock
        self.cloud = cloud
        self.biometrics = biometrics
        self.extensionFolder = extensionFolder
    }

    static func make(inMemory: Bool, clock: any AppClock = SystemClock(), syncingEnabled: Bool = true, defaults: UserDefaults? = nil, cloud: any CloudGateway = LiveCloudGateway(), biometrics: (any BiometricAuthenticating)? = nil, extensionFolder: URL? = nil, cloudEnabled: Bool? = nil) -> Dependencies {
        let storage = VaultStore(inMemory: inMemory, defaults: defaults)
        return assemble(storage: storage, isolated: inMemory, clock: clock, syncingEnabled: syncingEnabled,
                        cloud: cloud, biometrics: biometrics, extensionFolder: extensionFolder, cloudEnabled: cloudEnabled)
    }

    fileprivate static func assemble(storage: VaultStore, isolated: Bool,
                                     clock: any AppClock = SystemClock(), syncingEnabled: Bool = false,
                                     cloud: any CloudGateway, biometrics: (any BiometricAuthenticating)?,
                                     extensionFolder: URL?, cloudEnabled: Bool? = nil) -> Dependencies {
        let keychain = KeychainService(inMemory: isolated, preferences: storage.preferences)
        let biometrics = biometrics ?? LiveBiometrics(preferences: storage.preferences)
        let folder = extensionFolder ?? (isolated ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) : ExtensionBridge.defaultFolder())
        let forcedCloud = cloudEnabled
        let vault = VaultService(keychain: keychain, storage: storage, cloud: cloud, biometrics: biometrics, cloudEnabled: {
            if let forcedCloud { return forcedCloud }
            #if DEBUG
            // A signed-in test account can still have sync turned off. Unlock must
            // not maintain its remote header before the user connects the vault.
            if isolated, cloud is InMemoryCloudGateway { return storage.preferences.get(key: .cloudSync) }
            #endif
            return isolated ? false : storage.preferences.get(key: .cloudSync)
        })
        let sync = SyncCoordinator(storage: storage, cloud: cloud, syncingEnabled: syncingEnabled && !isolated)
        return Dependencies(vault: vault, storage: storage, keychain: keychain, sync: sync, clock: clock, cloud: cloud, biometrics: biometrics, extensionFolder: folder)
    }

    /// The process-wide graph. The only place a long-lived instance is created.
    static let live = Dependencies.make(inMemory: false)

    static func preview() -> Dependencies {
        test()
    }

    static func test(clock: any AppClock = SystemClock()) -> Dependencies {
        let suite = "open2fa.preview.\(UUID().uuidString)"
        let defaults = UserDefaultsService.isolatedSuite(suite)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        #if DEBUG
        let graph = make(inMemory: true, clock: clock, syncingEnabled: false, defaults: defaults,
                         cloud: InMemoryCloudGateway(), biometrics: StubBiometrics(), extensionFolder: folder)
        #else
        let graph = make(inMemory: true, clock: clock, syncingEnabled: false, defaults: defaults, extensionFolder: folder)
        #endif
        graph.bootstrap()
        return graph
    }

    func bootstrap() {
        guard !started else { return }
        try? FileManager.default.createDirectory(at: extensionFolder, withIntermediateDirectories: true)
        AppSettings.registerDefaults(in: preferences)
        storage.start()
        guard let action = vault.prepareStartup() else {
            sync.stop()
            return
        }
        started = true
        let hadAutoFill = preferences.bool(.autofill)
        Task { [preferences, extensionFolder] in
            do {
                try await ExtensionBridge.cleanObsoleteMetadata(in: extensionFolder, clearIdentities: hadAutoFill)
                preferences.set(false, for: .widgetNames)
                preferences.set(false, for: .autofill)
            } catch { _debugPrint("Extension metadata cleanup will retry at startup") }
        }
        if action == .resumeReplacement {
            Task {
                do { try await sync.replacement.resume(session: nil) }
                catch { sync.connectionFailed(error) }
            }
        } else {
            sync.startIfEnabled()
        }
    }
}

#if DEBUG
struct UITestLaunch {
    var seedPassword: String?
    var diskVault: UUID?
    var failFirstWrite = false
    var slowAccountReads = false
    var legacyVault = false
    var pickerFixture: UUID?
    var incomingBackup: String?
    var interruptCloudChange = false
    var accounts: [SeedAccount] = []
    var brokenCount = 0
    var biometrics: BiometricsMode = .none
    var cloud: CloudMode = .off
    var lockTimeout: Double?
    var defaults: [String: Bool] = [:]

    enum BiometricsMode: String { case none, success, failure, missingKey, removalFailure, retryReveal, retryTouchID }
    enum CloudMode: String {
        case off, empty, sameVault, unsignedHeader, foreignVault, offline, reconnectOnRetry
        case orphaned, changedAfterPreview, passwordConflict
        case conflict, counterConflict, remoteDeletion, damagedLocal, staleRepair, malformedAfterReview, unverified
    }

    struct SeedAccount: Decodable {
        var name: String
        var issuer: String
        var secret: String
        var type: String
        var counter: UInt
        var favorite: Bool
        var tags: [String]
        var period: Int
        var icon: String?

        enum CodingKeys: String, CodingKey {
            case name, issuer, secret, type, counter, favorite, tags, period, icon
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decode(String.self, forKey: .name)
            issuer = try container.decodeIfPresent(String.self, forKey: .issuer) ?? ""
            secret = try container.decode(String.self, forKey: .secret)
            type = try container.decodeIfPresent(String.self, forKey: .type) ?? "totp"
            counter = try container.decodeIfPresent(UInt.self, forKey: .counter) ?? 0
            favorite = try container.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
            period = try container.decodeIfPresent(Int.self, forKey: .period) ?? 30
            tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
            icon = try container.decodeIfPresent(String.self, forKey: .icon)
        }
    }

    static var isActive: Bool { ProcessInfo.processInfo.arguments.contains("-uiTesting") }

    static func current() -> UITestLaunch {
        let arguments = ProcessInfo.processInfo.arguments
        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
            return arguments[index + 1]
        }
        var launch = UITestLaunch()
        launch.seedPassword = value(after: "-uiSeedPassword")
        launch.diskVault = value(after: "-uiDiskVault").flatMap(UUID.init(uuidString:))
        launch.failFirstWrite = arguments.contains("-uiFailFirstWrite")
        launch.slowAccountReads = arguments.contains("-uiSlowAccountReads")
        launch.legacyVault = arguments.contains("-uiLegacyVault")
        launch.pickerFixture = value(after: "-uiPickerFixture").flatMap(UUID.init(uuidString:))
        launch.incomingBackup = value(after: "-uiIncomingBackup")
        launch.interruptCloudChange = arguments.contains("-uiInterruptCloudChange")
        launch.brokenCount = Int(value(after: "-uiBroken") ?? "") ?? 0
        launch.lockTimeout = Double(value(after: "-uiLockTimeout") ?? "")
        launch.biometrics = value(after: "-uiBiometrics").flatMap(BiometricsMode.init(rawValue:)) ?? .none
        launch.cloud = value(after: "-uiCloud").flatMap(CloudMode.init(rawValue:)) ?? .off
        if let raw = value(after: "-uiDefaults") {
            for pair in raw.split(separator: ",") {
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                if parts.count == 2 { launch.defaults[parts[0]] = parts[1] == "true" }
            }
        }
        if let json = ProcessInfo.processInfo.environment["UITEST_ACCOUNTS"]?.data(using: .utf8),
           let accounts = try? JSONDecoder().decode([SeedAccount].self, from: json) {
            launch.accounts = accounts
        }
        return launch
    }

    private func testDefaults() -> UserDefaults {
        let suite = UserDefaultsService.isolatedSuite("open2fa.uitest.\(diskVault ?? UUID())")
        if let timeout = lockTimeout {
            UserDefaultsService(suite).set(timeout, for: .lockTimeout)
        }
        for (key, value) in defaults { suite.set(value, forKey: key) }
        return suite
    }

    /// Simulate an encrypted document delivered by Files, using the same codec as export.
    static func backupFixture(_ fixture: String, in folder: URL) async throws -> URL {
        let account = AccountData(type: .HOTP, name: "anna", issuer: "Archive",
                                  secret: Data("12345678901234567890".utf8), counter: 1)
        var records = [account]
        if fixture == "conflicting" {
            let first = AccountData(type: .TOTP, name: "primary", issuer: "Work", secret: Data(repeating: 1, count: 20))
            var other = first
            other.name = "secondary"
            other.secret = Data(repeating: 2, count: 20)
            records += [first, other]
        }
        let data = try await BackupWriter.export(accounts: records, password: cloudPassword)
        let file = folder.appendingPathComponent("Example.o2fa")
        try data.write(to: file)
        return file
    }

    @MainActor
    static func dependencies(for launch: UITestLaunch) -> (Dependencies, InMemoryCloudGateway, StubBiometrics) {
        let cloud = InMemoryCloudGateway()
        if launch.interruptCloudChange {
            // The server accepted a password change but the reply never arrived.
            cloud.beforeHeaderReply = { [weak cloud] in
                cloud?.beforeHeaderReply = nil
                throw URLError(.networkConnectionLost)
            }
            cloud.replacementHook = { [weak cloud] step in
                guard step == .clear else { return }
                cloud?.replacementHook = nil
                throw URLError(.networkConnectionLost)
            }
        }
        let biometrics = StubBiometrics()
        switch launch.biometrics {
        case .none: biometrics.biometryType = .none
        case .success, .missingKey, .removalFailure: biometrics.result = .success(())
        case .failure: biometrics.result = .failure(URLError(.userAuthenticationRequired))
        case .retryReveal, .retryTouchID:
            // Fail exactly one prompt, then accept the user's explicit retry.
            let failAt = launch.biometrics == .retryTouchID ? 1 : 2
            if launch.biometrics == .retryTouchID { biometrics.biometryType = .touchID }
            biometrics.onPrompt = { [weak biometrics] in
                guard let biometrics else { return }
                biometrics.result = biometrics.calls == failAt ? .failure(URLError(.userAuthenticationRequired)) : .success(())
            }
        }
        switch launch.cloud {
        case .off: cloud.accountStatus = .noAccount
        case .orphaned:
            cloud.hasAccounts = true
        case .reconnectOnRetry:
            cloud.accountStatus = .couldNotDetermine
            cloud.accountStatusResponses = [.couldNotDetermine, .available]
        case .offline:
            cloud.accountStatus = .couldNotDetermine
            cloud.error = URLError(.notConnectedToInternet)
        case .empty, .sameVault, .unsignedHeader, .foreignVault, .changedAfterPreview, .passwordConflict, .conflict, .counterConflict,
             .remoteDeletion, .damagedLocal, .staleRepair, .malformedAfterReview, .unverified:
            cloud.accountStatus = .available
        }
        // A relaunch test reopens only its UUID-scoped database and preferences.
        // Never consult the app group, the user's legacy Realm, or the real Keychain.
        let id = launch.diskVault ?? UUID()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("open2fa-uitest-\(id)", isDirectory: true)
        var failNext = launch.failFirstWrite
        let store = VaultStore(inMemory: launch.diskVault == nil, url: folder.appendingPathComponent("vault.store"),
                               legacyRealmURL: folder.appendingPathComponent("legacy.realm"),
                               defaults: launch.testDefaults()) { point in
            guard failNext, point == .commitEdit || point == .commitImport else { return }
            failNext = false
            throw CocoaError(.fileWriteOutOfSpace)
        }
        let dependencies = Dependencies.assemble(storage: store, isolated: true, cloud: cloud,
                                                 biometrics: biometrics, extensionFolder: folder)
        if launch.slowAccountReads {
            // Hold the repository before it publishes each decrypted snapshot.
            dependencies.afterAccountDecryption = { try? await Task.sleep(for: .seconds(6)) }
        }
        dependencies.bootstrap()
        return (dependencies, cloud, biometrics)
    }

    /// Password used for a cloud-only header when the device itself has no vault yet.
    static let cloudPassword = "correct horse battery"

    @MainActor
    static func seed(_ dependencies: Dependencies, cloud: InMemoryCloudGateway, launch: UITestLaunch) async {
        if launch.legacyVault {
            try? await launch.seedLegacyVault(in: dependencies, cloud: cloud)
            return
        }
        if launch.cloud == .changedAfterPreview {
            await seedCloudHeader(into: cloud, password: cloudPassword, foreign: false)
            let replacement = cloud.header
            await seedCloudHeader(into: cloud, password: "older vault password", foreign: false)
            // Replace the remote vault between the user's first preview and its recheck.
            cloud.beforeHeaderRead = { [weak cloud] in
                cloud?.beforeHeaderRead = { [weak cloud] in
                    cloud?.beforeHeaderRead = nil
                    cloud?.header = replacement
                }
            }
            return
        }
        if launch.cloud == .sameVault || launch.cloud == .reconnectOnRetry, launch.seedPassword == nil {
            await seedCloudHeader(into: cloud, password: cloudPassword, foreign: false)
            return
        }
        guard let password = launch.seedPassword else { return }
        let saveKey = launch.biometrics != .none
        // `-uiDefaults alreadyInited=true` is applied before seeding. Unlock refuses to
        // create a vault while that flag is set, so clear it for the create call.
        dependencies.preferences.set(false, forKey: .alreadyInited)
        guard let session = try? await dependencies.vault.unlock(password: password, saveKey: saveKey, enforcePolicy: false) else { return }
        if saveKey { dependencies.preferences.set(true, forKey: .storageLocalKeychainEnable) }
        if launch.biometrics == .missingKey { try? dependencies.keychain.removeKey() }
        dependencies.keychain.failRemovals = launch.biometrics == .removalFailure
        let repository = AccountRepository(storage: dependencies.storage)
        repository.bind(session) {}
        let accounts = launch.accountData
        try? repository.importAll(accounts)
        try? launch.seedBrokenAccounts(in: dependencies.storage, version: KDFParams.current.cipherVersion)
        dependencies.preferences.set(true, forKey: .alreadyInited)
        switch launch.cloud {
        case .unverified:
            cloud.header = session.header
            for index in 1...3 {
                let id = index == 1 ? accounts.first?.id ?? UUID().uuidString : UUID().uuidString
                cloud.replacementRows[id] = AccountRecord(id: id, iv: Data(repeating: 1, count: 12),
                    accountData: Data(repeating: 2, count: 40), cipherVersion: KDFParams.current.cipherVersion,
                    isDeleted: false, modifiedAt: Date().addingTimeInterval(-Double(index) * 86400))
            }
            _ = try? await dependencies.connection.connect(session: session)
            dependencies.preferences.set(true, forKey: .cloudSync)
        case .conflict, .counterConflict, .remoteDeletion, .damagedLocal, .staleRepair, .malformedAfterReview:
            guard var remote = accounts.first else { return }
            if launch.cloud == .counterConflict {
                remote.counter = 1
            } else {
                remote.secret = Data(repeating: 0x67, count: 20)
            }
            remote.name = "Server account"
            let crypto = CryptoService(key: session.dek)
            defer { crypto.wipe() }
            guard let update = try? VaultService.reencrypted(remote, crypto: crypto) else { return }
            cloud.header = session.header
            let deleted = launch.cloud == .remoteDeletion
            cloud.replacementRows[remote.id] = AccountRecord(
                id: remote.id, iv: deleted ? Data() : update.iv, accountData: deleted ? Data() : update.accountData,
                cipherVersion: update.cipherVersion, isDeleted: deleted)
            if launch.cloud == .damagedLocal || launch.cloud == .staleRepair,
               var damaged = try? dependencies.storage.account(id: remote.id) {
                damaged.accountData = Data(repeating: 0, count: 40)
                try? dependencies.storage.upsert([damaged])
            }
            _ = try? await dependencies.connection.connect(session: session)
            dependencies.preferences.set(true, forKey: .cloudSync)
            if launch.cloud == .staleRepair {
                // The next server read sees an unreadable revision newer than the one the user reviewed.
                cloud.replacementRows[remote.id]?.accountData = Data(repeating: 0x42, count: 40)
            } else if launch.cloud == .malformedAfterReview {
                // A previously valid conflict now points to a truncated cloud record.
                cloud.replacementRows[remote.id]?.accountData = Data()
            }
        case .sameVault:
            cloud.header = session.header
        case .passwordConflict:
            cloud.header = session.header
            var concurrent = session.header
            concurrent.revision += 1
            concurrent.authenticate(dek: session.dek)
            cloud.competingUpdate = concurrent
        case .unsignedHeader:
            // Earlier v2 records need password verification on the first connection.
            var header = session.header
            header.authenticator = nil
            cloud.header = header
        case .foreignVault:
            var foreign = session.header
            foreign.dekCheck = (try? VaultHeader.makeCheck(dek: Data(repeating: 0x99, count: 32))) ?? foreign.dekCheck
            cloud.header = foreign
        default:
            break
        }
    }

    private var accountData: [AccountData] {
        accounts.compactMap { seed in
            guard let secret = seed.secret.base32DecodedData else { return nil }
            return AccountData(type: seed.type == "hotp" ? .HOTP : .TOTP, name: seed.name, issuer: seed.issuer, secret: secret,
                               counter: seed.counter, period: seed.period, isFavorite: seed.favorite, tags: seed.tags, icon: seed.icon)
        }
    }

    @MainActor
    private func seedBrokenAccounts(in storage: VaultStore, version: Int) throws {
        guard brokenCount > 0 else { return }
        let broken = (0..<brokenCount).map { index in
            AccountRecord(id: "broken-\(index)", iv: Data(repeating: 1, count: 12), accountData: Data(repeating: 2, count: 40),
                          cipherVersion: version, isDeleted: false)
        }
        try storage.upsert(broken)
    }

    @MainActor
    private func seedLegacyVault(in dependencies: Dependencies, cloud: InMemoryCloudGateway) async throws {
        let password = seedPassword ?? Self.cloudPassword
        let salt = try CryptoService.generateSalt()
        let key = try await CryptoService.deriveKey(password: password, salt: Data(salt.utf8), iterations: KDFParams.legacy.iterations)
        let check = try JSONEncoder().encode(AccountData(name: "check", issuer: "test", secret: Data([1])))
        let sealed = try VaultCryptography.seal(plaintext: check, key: key, aad: nil)
        let legacy = PublicEncryptData(salt: salt, iv_kvc: Array(sealed.iv), kvc: sealed.ciphertext)
        if self.cloud == .sameVault { cloud.publicData = [legacy] }
        if self.cloud == .passwordConflict {
            // Another device upgraded this vault and then changed its password.
            await Self.seedCloudHeader(into: cloud, password: "changed on another device", foreign: false, legacyKey: key)
        }
        guard seedPassword != nil else { return }
        try dependencies.keychain.apply(legacy)
        let records = try accountData.map { account in
            let blob = try VaultCryptography.seal(plaintext: JSONEncoder().encode(account), key: key, aad: nil)
            return AccountRecord(id: account.id, iv: blob.iv, accountData: blob.ciphertext,
                                 cipherVersion: KDFParams.legacy.cipherVersion, isDeleted: false)
        }
        try dependencies.storage.upsert(records)
        try seedBrokenAccounts(in: dependencies.storage, version: KDFParams.legacy.cipherVersion)
        dependencies.preferences.set(true, forKey: .alreadyInited)
    }

    @MainActor
    private static func seedCloudHeader(into cloud: InMemoryCloudGateway, password: String, foreign: Bool,
                                        legacyKey: Data? = nil) async {
        let storage = VaultStore(inMemory: true, defaults: UserDefaultsService.isolatedSuite()).start()
        let keychain = KeychainService(inMemory: true, preferences: storage.preferences)
        let vault = VaultService(keychain: keychain, storage: storage, cloud: cloud, biometrics: StubBiometrics(), cloudEnabled: { false })
        guard let session = try? await vault.unlock(password: password, saveKey: false, enforcePolicy: false) else { return }
        if foreign {
            var header = session.header
            header.dekCheck = (try? VaultHeader.makeCheck(dek: Data(repeating: 0x99, count: 32))) ?? header.dekCheck
            cloud.header = header
        } else if let legacyKey {
            var header = session.header
            header.legacyWrapped = try? VaultHeader.makeLegacyWrapped(legacyKey, dek: session.dek)
            header.authenticate(dek: session.dek)
            cloud.header = header
        } else {
            cloud.header = session.header
        }
    }
}
#endif
