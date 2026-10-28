import XCTest
@testable import open2fa

@MainActor
final class CopyCodeIntentTests: AppTestCase {
    func testFindsByNameOrIssuer() async throws {
        _ = try await TestVault.unlockedApp(env: env, accounts: [Sample.totp(name: "Alice", issuer: "GitHub")])
        try env.keychain.setKey(Data(repeating: 0x11, count: 32))
        let byName = try await AccountReader.code(named: "ali", dependencies: env.dependencies, biometrics: env.biometrics)
        XCTAssertNotNil(byName)
        let byIssuer = try await AccountReader.code(named: "git", dependencies: env.dependencies, biometrics: env.biometrics)
        XCTAssertEqual(byIssuer, byName)
        let missing = try await AccountReader.code(named: "nope", dependencies: env.dependencies, biometrics: env.biometrics)
        XCTAssertNil(missing)
        env.biometrics.result = .failure(URLError(.userAuthenticationRequired))
        do {
            _ = try await AccountReader.code(named: "ali", dependencies: env.dependencies, biometrics: env.biometrics)
            XCTFail()
        } catch is URLError {} catch { XCTFail("\(error)") }
    }
}
