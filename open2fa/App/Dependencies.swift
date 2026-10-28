import Foundation

@MainActor
final class Dependencies {
    let vault: VaultService
    let storage: VaultStore
    let keychain: KeychainService
    let sync: SyncCoordinator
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

    static func make(inMemory: Bool, clock: any AppClock = SystemClock(), syncingEnabled: Bool = true, defaults: UserDefaults = .standard, cloud: any CloudGateway = LiveCloudGateway(), biometrics: any BiometricAuthenticating = LiveBiometrics(), extensionFolder: URL = ExtensionBridge.defaultFolder(), cloudEnabled: Bool? = nil) -> Dependencies {
        UserDefaultsService.defaults = defaults
        let keychain = KeychainService(inMemory: inMemory)
        let storage = VaultStore(inMemory: inMemory)
        let forcedCloud = cloudEnabled
        let vault = VaultService(keychain: keychain, storage: storage, cloud: cloud, biometrics: biometrics, cloudEnabled: {
            if let forcedCloud { return forcedCloud }
            return inMemory ? false : UserDefaultsService.get(key: .cloudSync)
        })
        let sync = SyncCoordinator(storage: storage, cloud: cloud, syncingEnabled: syncingEnabled && !inMemory)
        return Dependencies(vault: vault, storage: storage, keychain: keychain, sync: sync, clock: clock, cloud: cloud, biometrics: biometrics, extensionFolder: extensionFolder)
    }

    /// The process-wide graph. The only place a long-lived instance is created.
    static let live = Dependencies.make(inMemory: false)

    static func preview() -> Dependencies {
        #if DEBUG
        make(inMemory: true, syncingEnabled: false, cloud: InMemoryCloudGateway(), biometrics: StubBiometrics())
        #else
        make(inMemory: true, syncingEnabled: false)
        #endif
    }

    static func test(clock: any AppClock = SystemClock()) -> Dependencies {
        #if DEBUG
        make(inMemory: true, clock: clock, syncingEnabled: false, cloud: InMemoryCloudGateway(), biometrics: StubBiometrics())
        #else
        make(inMemory: true, clock: clock, syncingEnabled: false)
        #endif
    }

    func bootstrap() {
        sync.startIfEnabled()
    }
}
