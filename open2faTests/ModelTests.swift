import XCTest
import CloudKit
@testable import open2fa

@MainActor
final class ModelTests: AppTestCase {
    func testAccountRecordIsLive() {
        let live = AccountRecord(id: "a", iv: Data([1]), accountData: Data([2]), cipherVersion: 2, isDeleted: false)
        XCTAssertTrue(live.isLive)
        var deleted = live
        deleted.isDeleted = true
        XCTAssertFalse(deleted.isLive)
        var empty = live
        empty.accountData = Data()
        XCTAssertFalse(empty.isLive)
    }

    func testCurrentCodeCopiesFields() {
        let created = Date(timeIntervalSince1970: 10)
        let account = AccountData(id: "id", type: .HOTP, name: "n", issuer: "i", secret: Data([1]), counter: 4,
                                  created: created, digits: 8, period: 30, algorithm: .sha256, isFavorite: true, tags: ["t"], steam: false)
        let now = Date(timeIntervalSince1970: 0)
        let row = AccountCurrentCode(account, currentCode: "123456", now: now)
        XCTAssertEqual(row.id, "id")
        XCTAssertEqual(row.name, "n")
        XCTAssertEqual(row.issuer, "i")
        XCTAssertEqual(row.hotpCounter, 4)
        XCTAssertEqual(row.digits, 8)
        XCTAssertEqual(row.algorithm, .sha256)
        XCTAssertEqual(row.tags, ["t"])
        XCTAssertEqual(row.remaining(at: now), 30)
        XCTAssertEqual(row.remaining(at: Date(timeIntervalSince1970: 29.5)), 0.5, accuracy: 0.001)
        var zero = row
        zero.period = 0
        XCTAssertEqual(zero.remaining(at: now), 1)
    }

    func testCurrentCodeSort() {
        let early = AccountCurrentCode(AccountData(name: "a", issuer: "", secret: Data([1]), created: Date(timeIntervalSince1970: 1)), currentCode: nil)
        let laterFavorite = AccountCurrentCode(AccountData(name: "b", issuer: "", secret: Data([1]), created: Date(timeIntervalSince1970: 5), isFavorite: true), currentCode: nil)
        XCTAssertEqual([early, laterFavorite].sorted().map(\.name), ["b", "a"])
    }

    func testErrorText() {
        for error in [AccountEditorError.locked, .incorrectSecret, .cannotEncrypt, .emptyName, .notFound] {
            XCTAssertFalse(error.errorDescription?.isEmpty ?? true)
        }
        for error in [TransferError.readFailed, .wrongPassword, .wrongFormat, .cannotEncode, .nothingToImport] {
            XCTAssertFalse(error.errorDescription?.isEmpty ?? true)
        }
        let vault: [VaultUnlockError] = [.wrongPassword, .needsRecovery, .weakPassword(.tooShort), .incompleteVault, .cryptoFailure, .keyNotSaved, .needsPassword, .cloudUnavailable, .headerConflict,
                                         .cloudUpgrade(.unavailable), .cloudUpgrade(.passwordChanged), .cloudUpgrade(.mismatch)]
        for error in vault {
            XCTAssertFalse(error.userFacingMessage.isEmpty)
        }
        XCTAssertEqual(VaultUnlockError.weakPassword(.tooShort).userFacingMessage, L10n.Password.tooShort)
    }

    func testLoginErrorMapping() {
        XCTAssertEqual(LoginViewModel.errorType.from(.wrongPassword).error, .passwordIncorrect)
        XCTAssertEqual(LoginViewModel.errorType.from(.needsRecovery).error, .needsRecovery)
        XCTAssertEqual(LoginViewModel.errorType.from(.incompleteVault).error, .needsRecovery)
        XCTAssertEqual(LoginViewModel.errorType.from(.weakPassword(.tooShort)).error, .weakPassword)
        XCTAssertEqual(LoginViewModel.errorType.from(.keyNotSaved).error, .keyNotSaved)
        XCTAssertEqual(LoginViewModel.errorType.from(.cryptoFailure).error, .cannotCreateCore2FA)
        XCTAssertEqual(LoginViewModel.errorType.from(.needsPassword).error, .vault)
        XCTAssertEqual(LoginViewModel.errorType.from(.cloudUnavailable).error, .vault)
        XCTAssertEqual(LoginViewModel.errorType.from(.headerConflict).error, .vault)
    }

    func testForeignListKeepsLineNumbersAndHidesSecrets() throws {
        let data = Data("otpauth://totp/A?secret=JBSWY3DPEHPK3PXP\n\nmalformed\n  otpauth://totp/B?secret=BAD! \n".utf8)
        let decoded = try ForeignBackup.decode(data)
        XCTAssertEqual(decoded.accounts.count, 1)
        XCTAssertEqual(decoded.issues.map(\.id), [3, 4])
        XCTAssertFalse(decoded.issues[1].message.contains("BAD"))
    }

    func testIssuerIcons() {
        XCTAssertEqual(IssuerIcon.symbol(for: "Google"), "g.circle")
        XCTAssertEqual(IssuerIcon.symbol(for: "GitHub"), "chevron.left.forwardslash.chevron.right")
        XCTAssertEqual(IssuerIcon.symbol(for: "Apple"), "apple.logo")
        XCTAssertEqual(IssuerIcon.symbol(for: "Steam"), "gamecontroller")
        XCTAssertEqual(IssuerIcon.symbol(for: "AWS"), "shippingbox")
        XCTAssertEqual(IssuerIcon.symbol(for: "Bank"), "creditcard")
        XCTAssertEqual(IssuerIcon.symbol(for: "Mail"), "envelope")
        XCTAssertEqual(IssuerIcon.symbol(for: ""), "lock.shield")
        XCTAssertEqual(IssuerIcon.symbol(for: "Unknown"), "key")
    }

    func testAppSettingsDefaultTimeout() {
        AppSettings.registerDefaults(in: env.preferences)
        #if targetEnvironment(macCatalyst)
        XCTAssertEqual(env.preferences.double(.lockTimeout), 300)
        #else
        XCTAssertEqual(env.preferences.double(.lockTimeout), 60)
        #endif
        env.preferences.set(15, for: .lockTimeout)
        AppSettings.registerDefaults(in: env.preferences)
        XCTAssertEqual(env.preferences.double(.lockTimeout), 15)
    }

    func testDocumentAndPublicDataRoundTrip() throws {
        let header = PublicEncryptData(salt: "abc", iv_kvc: [1, 2], kvc: Data([3]), params: .legacy)
        let file = AccountsFileStruct(exportKDF: ExportKDF(iterations: 1, salt: "s"), iv: [9], accounts: Data([4]))
        let document = try O2FADocument(data: JSONEncoder().encode(file))
        let data = document.data
        XCTAssertEqual(try JSONDecoder().decode(AccountsFileStruct.self, from: data).iv, [9])

        let record = header.record
        let restored = try XCTUnwrap(PublicEncryptData(from: record))
        XCTAssertEqual(restored, header)
    }
}
