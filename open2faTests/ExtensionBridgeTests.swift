import XCTest
@testable import open2fa

@MainActor
final class ExtensionBridgeTests: AppTestCase {
    func testWidgetFile() throws {
        let account = Sample.totp(name: "alice", issuer: "GitHub")
        var favorite = account
        favorite.isFavorite = true
        ExtensionBridge.writeWidget(codes: [favorite], enabled: true, folder: env.folder)
        let items = ExtensionBridge.readWidget(folder: env.folder)
        XCTAssertEqual(items.first?.issuer, "GitHub")
        XCTAssertEqual(items.first?.name, "alice")
        XCTAssertEqual(items.first?.favorite, true)
        ExtensionBridge.writeWidget(codes: [favorite], enabled: false, folder: env.folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: env.folder.appendingPathComponent("widget.json").path))
    }

    func testAutofillOmitsSecret() throws {
        let account = Sample.totp()
        let record = AccountRecord(id: account.id, iv: Data([1]), accountData: Data("ciphertext".utf8), cipherVersion: 2, isDeleted: false)
        let tombstone = AccountRecord(id: "gone", iv: Data([2]), accountData: Data("secret".utf8), cipherVersion: 2, isDeleted: true)
        ExtensionBridge.writeAutofill(records: [record, tombstone], labels: [account.id: (issuer: account.issuer, name: account.name)],
                                      enabled: true, folder: env.folder, updatesCredentialStore: false)
        let url = env.folder.appendingPathComponent("autofill.json")
        let bytes = try Data(contentsOf: url)
        XCTAssertFalse(String(data: bytes, encoding: .utf8)?.contains(Sample.secretBase32) ?? true)
        XCTAssertNil(bytes.range(of: Sample.secret.base64EncodedData()))
        let rows = try JSONDecoder().decode([ExtensionBridge.AutofillRecord].self, from: bytes)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].issuer, account.issuer)

        let unlabeled = AccountRecord(id: "plain", iv: Data(), accountData: Data([1]), cipherVersion: 2, isDeleted: false)
        ExtensionBridge.writeAutofill(records: [unlabeled], labels: [:], enabled: true, folder: env.folder, updatesCredentialStore: false)
        let again = try JSONDecoder().decode([ExtensionBridge.AutofillRecord].self, from: Data(contentsOf: url))
        XCTAssertEqual(again[0].issuer, "")
        XCTAssertEqual(again[0].name, "")

        ExtensionBridge.writeAutofill(records: [record], labels: [:], enabled: false, folder: env.folder, updatesCredentialStore: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
