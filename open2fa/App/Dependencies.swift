import Foundation

@MainActor
final class Dependencies {
    let vault: VaultService
    let storage: VaultStore
    let keychain: KeychainService
    let sync: SyncCoordinator
    let clock: any AppClock

    init(vault: VaultService, storage: VaultStore, keychain: KeychainService, sync: SyncCoordinator, clock: any AppClock) {
        self.vault = vault
        self.storage = storage
        self.keychain = keychain
        self.sync = sync
        self.clock = clock
    }

    static func make(inMemory: Bool, clock: any AppClock = SystemClock(), syncingEnabled: Bool = true, defaults: UserDefaults = .standard) -> Dependencies {
        UserDefaultsService.defaults = defaults
        let keychain = KeychainService(inMemory: inMemory)
        let storage = VaultStore(inMemory: inMemory)
        let vault = VaultService(keychain: keychain, storage: storage, cloudEnabled: {
            inMemory ? false : UserDefaultsService.get(key: .cloudSync)
        })
        let sync = SyncCoordinator(storage: storage, syncingEnabled: syncingEnabled && !inMemory)
        return Dependencies(vault: vault, storage: storage, keychain: keychain, sync: sync, clock: clock)
    }

    /// The process-wide graph. The only place a long-lived instance is created.
    static let live = Dependencies.make(inMemory: false)

    static func preview() -> Dependencies {
        make(inMemory: true, syncingEnabled: false)
    }

    static func test(clock: any AppClock = SystemClock()) -> Dependencies {
        make(inMemory: true, clock: clock, syncingEnabled: false)
    }

    func bootstrap() {
        sync.startIfEnabled()
    }
}
