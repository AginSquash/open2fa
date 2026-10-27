import XCTest
@testable import Open2FACore

final class BackupTests: XCTestCase {
    private let password = "correct horse battery"

    func testFrozenBackups() async throws {
        let v8 = try await BackupReader.accounts(from: fixture("backup_v8.o2fa"), password: password)
        XCTAssertEqual(v8.map(\.id), ["golden-totp"])
        let v7 = try await BackupReader.accounts(from: fixture("backup_v7.o2fa"), password: password)
        XCTAssertEqual(v7.map(\.name), ["golden"])
        let legacy = try await BackupReader.accounts(from: fixture("legacy_codes.o2fa"), password: password)
        XCTAssertEqual(Set(legacy.map(\.name)), ["golden", "counter"])
        XCTAssertEqual(legacy.first { $0.name == "counter" }?.type, .HOTP)
    }

    func testWriterRoundTrip() async throws {
        let account = AccountData(name: "n", issuer: "i", secret: Data([1, 2, 3, 4]))
        let file = try await BackupWriter.seal(accounts: [account], password: password)
        let data = try JSONEncoder().encode(file)
        let opened = try await BackupReader.accounts(from: data, password: password)
        XCTAssertEqual(opened.first?.secret, account.secret)
        do {
            _ = try await BackupReader.accounts(from: data, password: "wrong password!!")
            XCTFail("wrong password must fail")
        } catch BackupReadError.wrongPassword {}
    }

    private func fixture(_ name: String) throws -> Data {
        let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: name, withExtension: nil)
        return try Data(contentsOf: try XCTUnwrap(url))
    }
}
