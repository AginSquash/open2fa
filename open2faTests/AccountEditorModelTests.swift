import XCTest
@testable import open2fa

@MainActor
final class AccountEditorModelTests: AppTestCase {
    func testLastTagRemovalMustNotHideEverything() async throws {
        var tagged = Sample.totp()
        tagged.tags = ["Work"]
        let app = try await TestVault.unlockedApp(env: env, accounts: [tagged, Sample.totp(name: "second")])
        app.codes.selectedTag = "Work"
        try app.editor?.delete(id: tagged.id)
        XCTAssertTrue(app.codes.availableTags.isEmpty)
        XCTAssertEqual(app.codes.visible().count, 1)
    }

    func testHigherCounterFromGoogleMustNotBeSilentlySkipped() async throws {
        let account = Sample.hotp(counter: 1)
        let app = try await TestVault.unlockedApp(env: env, accounts: [account])
        let input = MigrationPayloadFixture.otp(secret: account.secret, name: account.name, issuer: account.issuer,
                                                algorithm: 1, digits: 1, type: 1, counter: 25)
        let url = MigrationPayloadFixture.url(accounts: [input])
        let review = ImportViewModel(app: app)
        try review.reviewGoogle(url)
        let plan = try XCTUnwrap(review.pendingPreview?.plan)
        XCTAssertEqual(plan.updates.first?.counter, 25)
        XCTAssertEqual(plan.previousCounters[account.id], 1)
        XCTAssertTrue(review.selectedUpdates.isEmpty)
        XCTAssertEqual(plan.omitted, 1)
        XCTAssertEqual(plan.skipped, 0)
        await review.confirmImport()
        XCTAssertEqual(app.codes.accountData.first?.counter, 1)
        XCTAssertTrue(review.alertObject?.message.contains(String(format: String(localized: "Updates declined: %d"), 1)) == true)

        try review.reviewGoogle(url)
        review.selectedUpdates = [account.id]
        await review.confirmImport()
        XCTAssertEqual(app.codes.accountData.first?.counter, 25)
        let older = MigrationPayloadFixture.otp(secret: account.secret, name: account.name, issuer: account.issuer,
                                                algorithm: 1, digits: 1, type: 1, counter: 1)
        try review.reviewGoogle(MigrationPayloadFixture.url(accounts: [older]))
        XCTAssertEqual(review.pendingPreview?.plan.updates.count, 0)
        XCTAssertEqual(review.pendingPreview?.skipped, 1)
        await review.confirmImport()
        XCTAssertTrue(review.alertObject?.message.contains(String(format: String(localized: "Duplicates: %d"), 1)) == true)
        XCTAssertEqual(app.codes.accountData.first?.counter, 25)
        XCTAssertEqual(try env.storage.accounts().count, 1)
    }

    func testPinAndIncrementUseTheLatestDiskRow() async throws {
        let path = env.folder.appendingPathComponent("account-edits.store")
        func open() -> VaultStore {
            VaultStore(inMemory: false, url: path, legacyRealmURL: env.folder.appendingPathComponent("absent.realm"),
                       defaults: env.defaults).start()
        }
        let store = open()
        let session = try TestVault.fastSession(storage: store)
        let repository = AccountRepository(storage: store)
        let other = AccountRepository(storage: store)
        repository.resume(session)
        other.resume(session)
        var account = Sample.hotp(counter: 1)
        try repository.add(account)
        let list = CodesListModel(clock: SystemClock())
        list.apply(repository)
        let editor = AccountEditorModel(repository: repository, codes: list)
        try await other.refresh()
        account.counter = 25
        account.tags = ["New"]
        try other.update(account)
        try editor.setFavorite(id: account.id, true)
        let reopened = AccountRepository(storage: open())
        reopened.resume(session)
        let pinned = try XCTUnwrap(reopened.account(id: account.id))
        XCTAssertEqual(pinned.counter, 25)
        XCTAssertEqual(pinned.tags, ["New"])
        XCTAssertTrue(pinned.isFavorite)
        try editor.advanceHOTP(id: account.id)
        try editor.advanceHOTP(id: account.id)
        XCTAssertEqual(try repository.account(id: account.id)?.counter, 27)
    }

    func testStaleFormAndReorderNeverOverwriteAnotherSecretOrDeletion() async throws {
        let original = Sample.hotp()
        let second = Sample.totp()
        let app = try await TestVault.unlockedApp(env: env, accounts: [original, second])
        let editor = try XCTUnwrap(app.editor)
        let firstRow = try XCTUnwrap(app.codes.codes.first { $0.id == original.id }?.source)
        let header = try XCTUnwrap(env.storage.vaultHeader())
        let peer = AccountRepository(storage: env.storage)
        peer.resume(VaultSession(dek: Data(repeating: 0x11, count: 32), legacyKey: nil, header: header))
        try await peer.refresh()
        var newer = original
        newer.secret = Sample.rfcSecret
        newer.tags = ["fresh"]
        try peer.update(newer)
        XCTAssertThrowsError(try editor.advanceHOTP(id: original.id))
        try editor.move(idsInOrder: [second.id, original.id])
        let current = try XCTUnwrap(peer.account(id: original.id))
        XCTAssertEqual(current.secret, newer.secret)
        XCTAssertEqual(current.tags, newer.tags)
        XCTAssertThrowsError(try editor.edit(original, replacing: firstRow))
        XCTAssertThrowsError(try editor.delete(id: original.id, replacing: firstRow))
        try await peer.refresh()
        try peer.delete(id: original.id)
        let before = try env.storage.pendingAccounts()
        XCTAssertThrowsError(try editor.move(idsInOrder: [original.id, second.id]))
        XCTAssertThrowsError(try editor.setFavorite(id: original.id, true))
        XCTAssertTrue(try XCTUnwrap(env.storage.account(id: original.id)).isDeleted)
        XCTAssertEqual(try env.storage.pendingAccounts().sorted { $0.id < $1.id }, before.sorted { $0.id < $1.id })
    }

    func testAddValidation() async throws {
        let app = try await TestVault.unlockedApp(env: env)
        let editor = try XCTUnwrap(app.editor)
        XCTAssertThrowsError(try editor.add(name: "   ", issuer: "", secret: Sample.secretBase32)) { if case AccountEditorError.emptyName = $0 {} else { XCTFail() } }
        XCTAssertThrowsError(try editor.add(name: "a", issuer: "", secret: "!!!")) { if case AccountEditorError.incorrectSecret = $0 {} else { XCTFail() } }
        XCTAssertThrowsError(try editor.add(name: "a", issuer: "", secret: Sample.secretBase32, digits: 9)) { XCTAssertEqual($0 as? OTPAuthURL.ParseError, .invalidParameter("digits")) }
        XCTAssertThrowsError(try editor.add(name: "one", issuer: "GitHub", secret: Sample.secretBase32, period: 0))
        try editor.add(name: "one", issuer: "GitHub", secret: Sample.secretBase32, period: 30)
        let header = try XCTUnwrap(env.storage.vaultHeader())
        let reader = AccountRepository(storage: env.storage)
        reader.bind(VaultSession(dek: Data(repeating: 0x11, count: 32), legacyKey: nil, header: header)) {}
        try await reader.refresh()
        XCTAssertEqual(reader.lastAccounts.first { $0.name == "one" }?.period, 30)
        try editor.add(name: "two", issuer: "", secret: Sample.secretBase32)

        XCTAssertEqual(app.codes.accountData.first { $0.name == "two" }?.sortOrder, 1)
        let repo = AccountRepository(storage: env.storage)
        repo.suspendCrypto()
        let bare = AccountEditorModel(repository: repo, codes: app.codes)
        XCTAssertThrowsError(try bare.add(name: "x", issuer: "", secret: Sample.secretBase32)) { if case AccountEditorError.cannotEncrypt = $0 {} else { XCTFail() } }
    }

    func testEditDeleteFavoriteMoveAndHOTP() async throws {
        let app = try await TestVault.unlockedApp(env: env, accounts: [Sample.totp(name: "keep"), Sample.hotp()])
        let editor = try XCTUnwrap(app.editor)

        var account = try XCTUnwrap(app.codes.accountData.first { $0.name == "keep" })
        account.name = "   "
        XCTAssertThrowsError(try editor.edit(account)) { if case AccountEditorError.emptyName = $0 {} else { XCTFail() } }
        account.name = "renamed"
        account.modified_date = .distantPast
        try editor.edit(account)

        let reader = AccountRepository(storage: env.storage)
        let header = try XCTUnwrap(env.storage.vaultHeader())
        reader.bind(VaultSession(dek: Data(repeating: 0x11, count: 32), legacyKey: nil, header: header)) {}
        try await reader.refresh()
        let updated = try XCTUnwrap(reader.account(id: account.id))
        XCTAssertEqual(updated.name, "renamed")
        XCTAssertGreaterThan(updated.modified_date, .distantPast)

        let hotp = try XCTUnwrap(app.codes.codes.first { $0.type == .HOTP })
        let oldCode = hotp.currentCode
        try editor.advanceHOTP(id: hotp.id)

        XCTAssertNotEqual(app.codes.codes.first { $0.id == hotp.id }?.currentCode, oldCode)
        try editor.advanceHOTP(id: account.id)

        try editor.setFavorite(id: account.id, true)

        XCTAssertEqual(app.codes.codes.first?.id, account.id)

        if let favorite = app.codes.accountData.first(where: \.isFavorite) {
            try editor.setFavorite(id: favorite.id, false)

        }
        let ids = app.codes.codes.reversed().map(\.id)
        try editor.move(idsInOrder: ids)

        XCTAssertEqual(app.codes.codes.map(\.id), ids)

        try editor.delete(id: account.id)
        XCTAssertNil(app.codes.codes.first { $0.id == account.id })
    }

    func testExhaustedHOTPCounterDoesNotWrap() async throws {
        let account = Sample.hotp(counter: .max)
        let app = try await TestVault.unlockedApp(env: env, accounts: [account])
        let editor = try XCTUnwrap(app.editor)
        XCTAssertThrowsError(try editor.advanceHOTP(id: account.id)) { error in
            guard case AccountEditorError.counterExhausted = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(app.codes.accountData(id: account.id)?.counter, .max)
    }

    func testGoogleBatchParsesNamedDataAndRejectsWholeInvalidBatch() async throws {
        let app = try await TestVault.unlockedApp(env: env)
        let valid = MigrationPayloadFixture.otp(secret: Sample.secret, name: "valid", issuer: "i", algorithm: 1, digits: 1, type: 2)
        let bad = MigrationPayloadFixture.otp(secret: Sample.secret, name: "invalid", issuer: "i", algorithm: 99, digits: 1, type: 2)
        let batch = MigrationPayloadFixture.url(accounts: [valid, bad])
        for url in [batch, "otpauth-migration://offline", "otpauth-migration://offline?data",
                    batch + "&data=abcd", batch.replacingOccurrences(of: "?data=", with: "?other="),
                    "otpauth-migration://offline?data=____", "otpauth-migration://offline?data=AA=="] {
            XCTAssertThrowsError(try app.importService(merge: true).prepare(google: url))
            XCTAssertTrue(try env.storage.accounts().isEmpty)
        }
        let named = MigrationPayloadFixture.url(accounts: [valid]).replacingOccurrences(of: "?data=", with: "?unused=bad&data=")
        let review = ImportViewModel(app: app)
        try review.reviewGoogle(named)
        XCTAssertEqual(review.pendingPreview?.added.count, 1)
        XCTAssertTrue(try env.storage.accounts().isEmpty)
        await review.confirmImport()
        XCTAssertEqual(try env.storage.accounts().count, 1)
    }

    func testImportPreviewAndGAuth() async throws {
        let existing = Sample.totp(name: "alice")
        let app = try await TestVault.unlockedApp(env: env, accounts: [existing])
        let editor = try XCTUnwrap(app.editor)
        let duplicate = AccountData(name: existing.name, issuer: existing.issuer, secret: existing.secret)
        let preview = try editor.previewImport([duplicate, Sample.totp(name: "new")])
        XCTAssertEqual(preview.skipped, 1)
        try editor.commitImport(editor.previewImport([]))

        XCTAssertThrowsError(try app.importService(merge: true).prepare(google: "garbage"))
        let secret = Data([0x48, 0x65, 0x6c, 0x6c, 0x6f, 0x21, 0xde, 0xad, 0xbe, 0xef])
        let md5 = MigrationPayloadFixture.url(accounts: [MigrationPayloadFixture.otp(secret: secret, name: "m", issuer: "i", algorithm: 4, digits: 1, type: 2)])
        XCTAssertThrowsError(try app.importService(merge: true).prepare(google: md5))
        let unspecified = MigrationPayloadFixture.url(accounts: [MigrationPayloadFixture.otp(secret: secret, name: "u", issuer: "i", algorithm: 1, digits: 1, type: 0)])
        XCTAssertThrowsError(try app.importService(merge: true).prepare(google: unspecified))
        let digits = MigrationPayloadFixture.url(accounts: [
            MigrationPayloadFixture.otp(secret: secret, name: "six", issuer: "i", algorithm: 1, digits: 1, type: 2),
            MigrationPayloadFixture.otp(secret: Data(repeating: 0x12, count: 10), name: "eight", issuer: "i", algorithm: 1, digits: 2, type: 2)
        ])
        let review = ImportViewModel(app: app)
        try review.reviewGoogle(digits)
        await review.confirmImport()

        XCTAssertEqual(app.codes.accountData.first { $0.name == "six" }?.digits, 6)
        XCTAssertEqual(app.codes.accountData.first { $0.name == "eight" }?.digits, 8)
    }

    func testIconOnlyAndFavoriteOnlyEditsPersistAndPropagate() async throws {
        let app = try await TestVault.unlockedApp(env: env, accounts: [Sample.totp(name: "alice", issuer: "GitHub")])
        let editor = try XCTUnwrap(app.editor)

        var account = try XCTUnwrap(app.codes.accountData.first)
        account.icon = "github"
        account.modified_date = .distantPast
        try editor.edit(account)

        XCTAssertEqual(app.codes.codes.first?.icon, "github")

        let reader = AccountRepository(storage: env.storage)
        let header = try XCTUnwrap(env.storage.vaultHeader())
        reader.bind(VaultSession(dek: Data(repeating: 0x11, count: 32), legacyKey: nil, header: header)) {}
        try await reader.refresh()
        let persisted = try XCTUnwrap(reader.account(id: account.id))
        XCTAssertEqual(persisted.icon, "github")
        XCTAssertGreaterThan(persisted.modified_date, .distantPast)

        try editor.setFavorite(id: account.id, true)
        XCTAssertEqual(app.codes.codes.first?.isFavorite, true)
        XCTAssertEqual(app.codes.favoritesCount, 1)
    }
}
