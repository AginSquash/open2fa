import XCTest
@testable import open2fa

@MainActor
final class TransferTimerTests: AppTestCase {
    func testAutoHideExpiresAfter45SecondsAndWipesSecret() async throws {
        let vaultSession = try await TestVault.realSession(vault: env.vault)
        let app = AppModel(dependencies: env.dependencies)
        app.installPreviewSession(vaultSession)
        let account = Sample.totp(name: "alice", issuer: "GitHub")
        try app.importAccounts([account])
        let settings = try XCTUnwrap(app.settings)
        let auth = try await settings.authorizeSecret(id: account.id, password: TestVault.password)

        let clock = ManualClock(Date(timeIntervalSince1970: 1_700_000_000))
        let session = TransferSecretSession()
        let start = clock.now()
        session.open(serviceID: account.id, authorization: auth, settings: settings, clock: clock)

        XCTAssertFalse(session.readFailed)
        XCTAssertFalse(session.secret.isEmpty)
        XCTAssertNotNil(session.otpURI)
        XCTAssertNotNil(session.authorization)
        XCTAssertEqual(session.remainingSeconds(at: start), 45)
        XCTAssertFalse(session.isExpired)

        var writes = 0
        XCTAssertTrue(session.copyKey(at: start) { value, lifetime in
            writes += 1
            XCTAssertEqual(value, account.secret.base32EncodedString)
            XCTAssertFalse(value.contains(" "))
            XCTAssertEqual(lifetime, 60)
        })
        XCTAssertFalse(session.copyKey(at: start.addingTimeInterval(45)) { _, _ in writes += 1 })
        XCTAssertEqual(writes, 1)

        clock.advance(44)
        session.tick(at: clock.now())
        XCTAssertEqual(session.remainingSeconds(at: clock.now()), 1)
        XCTAssertFalse(session.isExpired)
        XCTAssertFalse(session.secret.isEmpty)

        clock.advance(1)
        session.tick(at: clock.now())
        XCTAssertTrue(session.isExpired)
        XCTAssertEqual(session.secret, "")
        XCTAssertNil(session.otpURI)
        XCTAssertNil(session.authorization)
        XCTAssertEqual(session.remainingSeconds(at: clock.now()), 0)
    }

    func testWipeImmediatelyClearsSecretAndAuthorizationOnBackground() async throws {
        let vaultSession = try await TestVault.realSession(vault: env.vault)
        let app = AppModel(dependencies: env.dependencies)
        app.installPreviewSession(vaultSession)
        let account = Sample.totp(name: "alice", issuer: "GitHub")
        try app.importAccounts([account])
        let settings = try XCTUnwrap(app.settings)
        let auth = try await settings.authorizeSecret(id: account.id, password: TestVault.password)

        let clock = ManualClock(Date(timeIntervalSince1970: 1_700_000_000))
        let session = TransferSecretSession()
        session.open(serviceID: account.id, authorization: auth, settings: settings, clock: clock)
        XCTAssertFalse(session.secret.isEmpty)
        XCTAssertNotNil(session.authorization)

        session.wipe()
        XCTAssertEqual(session.secret, "")
        XCTAssertNil(session.otpURI)
        XCTAssertNil(session.authorization)
        XCTAssertNil(session.expiresAt)
    }
}
