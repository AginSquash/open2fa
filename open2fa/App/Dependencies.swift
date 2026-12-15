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
        let keychain = KeychainService(inMemory: inMemory, preferences: storage.preferences)
        let biometrics = biometrics ?? LiveBiometrics(preferences: storage.preferences)
        let folder = extensionFolder ?? (inMemory ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) : ExtensionBridge.defaultFolder())
        let forcedCloud = cloudEnabled
        let vault = VaultService(keychain: keychain, storage: storage, cloud: cloud, biometrics: biometrics, cloudEnabled: {
            if let forcedCloud { return forcedCloud }
            return inMemory ? false : storage.preferences.get(key: .cloudSync)
        })
        let sync = SyncCoordinator(storage: storage, cloud: cloud, syncingEnabled: syncingEnabled && !inMemory)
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
    var legacyVault = false
    var twoFASFixture: UUID?
    var accounts: [SeedAccount] = []
    var brokenCount = 0
    var biometrics: BiometricsMode = .none
    var cloud: CloudMode = .off
    var lockTimeout: Double?
    var defaults: [String: Bool] = [:]

    enum BiometricsMode { case none, success, failure }
    enum CloudMode { case off, empty, sameVault, foreignVault, offline, conflict, unverified }

    struct SeedAccount: Decodable {
        var name: String
        var issuer: String
        var secret: String
        var type: String
        var counter: UInt
        var favorite: Bool
        var tags: [String]
        var period: Int

        enum CodingKeys: String, CodingKey {
            case name, issuer, secret, type, counter, favorite, tags, period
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
        launch.legacyVault = arguments.contains("-uiLegacyVault")
        launch.twoFASFixture = value(after: "-uiTwoFASFixture").flatMap(UUID.init(uuidString:))
        launch.brokenCount = Int(value(after: "-uiBroken") ?? "") ?? 0
        launch.lockTimeout = Double(value(after: "-uiLockTimeout") ?? "")
        switch value(after: "-uiBiometrics") {
        case "success": launch.biometrics = .success
        case "failure": launch.biometrics = .failure
        default: launch.biometrics = .none
        }
        switch value(after: "-uiCloud") {
        case "empty": launch.cloud = .empty
        case "sameVault": launch.cloud = .sameVault
        case "foreignVault": launch.cloud = .foreignVault
        case "conflict": launch.cloud = .conflict
        case "unverified": launch.cloud = .unverified
        case "offline": launch.cloud = .offline
        default: launch.cloud = .off
        }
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

    func applyStandardDefaults() {
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier ?? "com.vladvrublevsky.open2fa")
        if let timeout = lockTimeout {
            UserDefaultsService(.standard).set(timeout, for: .lockTimeout)
        }
        for (key, value) in defaults {
            UserDefaults.standard.set(value, forKey: key)
        }
    }

    @MainActor
    static func dependencies(for launch: UITestLaunch) -> (Dependencies, InMemoryCloudGateway, StubBiometrics) {
        let cloud = InMemoryCloudGateway()
        let biometrics = StubBiometrics()
        switch launch.biometrics {
        case .none: biometrics.biometryType = .none
        case .success: biometrics.result = .success(())
        case .failure: biometrics.result = .failure(URLError(.userAuthenticationRequired))
        }
        switch launch.cloud {
        case .off: cloud.accountStatus = .noAccount
        case .offline:
            cloud.accountStatus = .couldNotDetermine
            cloud.error = URLError(.notConnectedToInternet)
        case .empty, .sameVault, .foreignVault, .conflict, .unverified: cloud.accountStatus = .available
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("open2fa-uitest-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dependencies = Dependencies.make(inMemory: true, syncingEnabled: false, defaults: .standard, cloud: cloud, biometrics: biometrics, extensionFolder: folder, cloudEnabled: launch.cloud != .off)
        dependencies.bootstrap()
        return (dependencies, cloud, biometrics)
    }

    /// Password used for a cloud-only header when the device itself has no vault yet.
    static let cloudPassword = "correct horse battery"

    @MainActor
    static func seed(_ dependencies: Dependencies, cloud: InMemoryCloudGateway, launch: UITestLaunch) async {
        if launch.cloud == .sameVault, launch.seedPassword == nil {
            await seedCloudHeader(into: cloud, password: cloudPassword, foreign: false)
            return
        }
        guard let password = launch.seedPassword else { return }
        if launch.legacyVault {
            try? await seedLegacyVault(in: dependencies, password: password)
            return
        }
        let saveKey = launch.biometrics != .none
        // `-uiDefaults alreadyInited=true` is applied before seeding. Unlock refuses to
        // create a vault while that flag is set, so clear it for the create call.
        dependencies.preferences.set(false, forKey: .alreadyInited)
        guard let session = try? await dependencies.vault.unlock(password: password, saveKey: saveKey, enforcePolicy: false) else { return }
        if saveKey { dependencies.preferences.set(true, forKey: .storageLocalKeychainEnable) }
        let repository = AccountRepository(storage: dependencies.storage)
        repository.bind(session) {}
        let accounts = launch.accounts.compactMap { seed -> AccountData? in
            guard let secret = seed.secret.base32DecodedData else { return nil }
            return AccountData(type: seed.type == "hotp" ? .HOTP : .TOTP, name: seed.name, issuer: seed.issuer, secret: secret,
                               counter: seed.counter, period: seed.period, isFavorite: seed.favorite, tags: seed.tags)
        }
        try? repository.importAll(accounts)
        if launch.brokenCount > 0 {
            let broken = (0..<launch.brokenCount).map { index in
                AccountRecord(id: "broken-\(index)", iv: Data(repeating: 1, count: 12), accountData: Data(repeating: 2, count: 40),
                              cipherVersion: KDFParams.current.cipherVersion, isDeleted: false)
            }
            try? dependencies.storage.upsert(broken)
        }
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
        case .conflict:
            guard var remote = accounts.first else { return }
            remote.secret = Data(repeating: 0x67, count: 20)
            remote.name = "Server account"
            let crypto = CryptoService(key: session.dek)
            defer { crypto.wipe() }
            guard let update = try? VaultService.reencrypted(remote, crypto: crypto) else { return }
            cloud.header = session.header
            cloud.replacementRows[remote.id] = AccountRecord(id: remote.id, iv: update.iv, accountData: update.accountData,
                                                              cipherVersion: update.cipherVersion, isDeleted: false)
            _ = try? await dependencies.connection.connect(session: session)
            dependencies.preferences.set(true, forKey: .cloudSync)
        case .sameVault:
            cloud.header = session.header
        case .foreignVault:
            var foreign = session.header
            foreign.dekCheck = (try? VaultHeader.makeCheck(dek: Data(repeating: 0x99, count: 32))) ?? foreign.dekCheck
            cloud.header = foreign
        default:
            break
        }
    }

    @MainActor
    private static func seedLegacyVault(in dependencies: Dependencies, password: String) async throws {
        let salt = try CryptoService.generateSalt()
        let key = try await CryptoService.deriveKey(password: password, salt: Data(salt.utf8), iterations: KDFParams.legacy.iterations)
        let check = try JSONEncoder().encode(AccountData(name: "check", issuer: "test", secret: Data([1])))
        let sealed = try VaultCryptography.seal(plaintext: check, key: key, aad: nil)
        try dependencies.keychain.apply(PublicEncryptData(salt: salt, iv_kvc: Array(sealed.iv), kvc: sealed.ciphertext))
        dependencies.preferences.set(true, forKey: .alreadyInited)
    }

    @MainActor
    private static func seedCloudHeader(into cloud: InMemoryCloudGateway, password: String, foreign: Bool) async {
        let storage = VaultStore(inMemory: true, defaults: UserDefaultsService.isolatedSuite()).start()
        let keychain = KeychainService(inMemory: true, preferences: storage.preferences)
        let vault = VaultService(keychain: keychain, storage: storage, cloud: cloud, biometrics: StubBiometrics(), cloudEnabled: { false })
        guard let session = try? await vault.unlock(password: password, saveKey: false, enforcePolicy: false) else { return }
        if foreign {
            var header = session.header
            header.dekCheck = (try? VaultHeader.makeCheck(dek: Data(repeating: 0x99, count: 32))) ?? header.dekCheck
            cloud.header = header
        } else {
            cloud.header = session.header
        }
    }
}
#endif
