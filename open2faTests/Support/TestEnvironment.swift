import XCTest
@testable import open2fa

@MainActor
struct TestDeps {
    let dependencies: Dependencies
    let cloud: InMemoryCloudGateway
    let biometrics: StubBiometrics
    let defaults: UserDefaults
    let folder: URL
    let suiteName: String

    var preferences: UserDefaultsService { dependencies.preferences }
    var storage: VaultStore { dependencies.storage }
    var keychain: KeychainService { dependencies.keychain }
    var vault: VaultService { dependencies.vault }

    func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: folder)
    }
}

@MainActor
func makeTestDependencies(clock: any AppClock = ManualClock(Date(timeIntervalSince1970: 1_700_000_000)),
                           cloud: InMemoryCloudGateway = InMemoryCloudGateway(),
                           biometrics: StubBiometrics = StubBiometrics(),
                           cloudEnabled: Bool = false) -> TestDeps {
    let suiteName = "open2fa.tests.\(UUID().uuidString)"
    let defaults = UserDefaultsService.isolatedSuite(suiteName)
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("open2fa-tests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let dependencies = Dependencies.make(
        inMemory: true,
        clock: clock,
        syncingEnabled: false,
        defaults: defaults,
        cloud: cloud,
        biometrics: biometrics,
        extensionFolder: folder,
        cloudEnabled: cloudEnabled
    )
    dependencies.bootstrap()
    return TestDeps(dependencies: dependencies, cloud: cloud, biometrics: biometrics, defaults: defaults, folder: folder, suiteName: suiteName)
}

@MainActor
class AppTestCase: XCTestCase {
    var env: TestDeps!

    override func setUp() async throws {
        env = makeTestDependencies()
    }

    override func tearDown() async throws {
        env?.tearDown()
        env = nil
    }
}
