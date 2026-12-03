import XCTest
@testable import open2fa

@MainActor
final class CopyCodeIntentTests: AppTestCase {
    func testClipboardExpiryForHOTPAndForDisplayedTOTPStep() {
        let now = Date(timeIntervalSince1970: 59.9)
        XCTAssertEqual(SensitivePasteboard.expiration(for: .HOTP, step: 1, period: 30, at: now), now.addingTimeInterval(30))
        XCTAssertEqual(SensitivePasteboard.expiration(for: .TOTP, step: 1, period: 30, at: now), Date(timeIntervalSince1970: 60))
        XCTAssertNil(SensitivePasteboard.expiration(for: .TOTP, step: 1, period: 30, at: Date(timeIntervalSince1970: 60)))
        XCTAssertNil(SensitivePasteboard.expiration(for: .TOTP, step: 1, period: 30, at: Date(timeIntervalSince1970: 29)))
    }

    func testReadsOnlySelectedIDAfterAuthenticationAndExpiresAtBoundary() async throws {
        var selected = Sample.totp(name: "Alice", issuer: "GitHub")
        selected.secret = Sample.rfcSecret
        let other = Sample.totp(name: "Alice", issuer: "GitHub")
        _ = try await TestVault.unlockedApp(env: env, accounts: [selected, other])
        var broken = try XCTUnwrap(env.storage.account(id: other.id))
        broken.accountData = Data([0])
        try env.storage.upsert([broken])
        try env.keychain.setKey(Data(repeating: 0x11, count: 32))
        let now = Date(timeIntervalSince1970: 59.75)
        let clock = ManualClock(now)
        let deps = Dependencies(vault: env.vault, storage: env.storage, keychain: env.keychain, sync: env.dependencies.sync,
                                clock: clock, cloud: env.cloud, biometrics: env.biometrics, extensionFolder: env.folder)
        XCTAssertEqual(Set(try deps.storage.liveAccountIDs()), [selected.id, other.id])
        let copied = try await AccountReader.code(id: selected.id, dependencies: deps, biometrics: env.biometrics)
        XCTAssertEqual(copied?.code, selected.code(at: now))
        XCTAssertEqual(copied?.expires, Date(timeIntervalSince1970: 60))
        let missing = try await AccountReader.code(id: "Alice", dependencies: deps, biometrics: env.biometrics)
        XCTAssertNil(missing)
        env.biometrics.result = .failure(URLError(.userAuthenticationRequired))
        do {
            _ = try await AccountReader.code(id: selected.id, dependencies: deps, biometrics: env.biometrics)
            XCTFail("Expected authentication failure")
        } catch is URLError {}
    }
}
