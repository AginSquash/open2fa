import Darwin
import RealmSwift
import XCTest
@testable import open2fa

@MainActor
final class BulkPerformanceTests: AppTestCase {
    func testColdRealmAndImport1000() async throws {
        let items = (0..<1000).map { AccountData(id: "sample-\($0)", name: "Account \($0)", issuer: "fixture",
                                                secret: Sample.secret, sortOrder: $0) }
        let session = try TestVault.fastSession(storage: env.storage)
        let realm = env.folder.appendingPathComponent("source.realm")
        let crypto = CryptoService(key: session.dek)
        defer { crypto.wipe() }
        try autoreleasepool {
            let config = Realm.Configuration(fileURL: realm, schemaVersion: 2, objectTypes: [AccountObject.self, VaultHeaderObject.self])
            let source = try Realm(configuration: config)
            try source.write {
                for account in items {
                    let blob = try VaultService.reencrypted(account, crypto: crypto)
                    let row = AccountObject()
                    row.id = blob.id
                    row.iv = blob.iv
                    row.account_data = blob.accountData
                    row.cipherVersion = blob.cipherVersion
                    source.add(row)
                }
                let header = VaultHeaderObject()
                header.payload = try JSONEncoder().encode(session.header)
                source.add(header)
            }
        }
        let started = ProcessInfo.processInfo.systemUptime
        let migrated = VaultStore(inMemory: false, url: env.folder.appendingPathComponent("migrated.store"),
                                  legacyRealmURL: realm, defaults: env.defaults).start()
        let coldReader = AccountRepository(storage: migrated)
        var coldDecrypts = 0
        coldReader.didDecrypt = { coldDecrypts += $0 }
        coldReader.resume(session)
        _ = try await coldReader.refresh()
        XCTAssertEqual(coldReader.lastAccounts.count, items.count)
        print("OPEN2FA_PROFILE cold_seconds=\(ProcessInfo.processInfo.systemUptime - started) cold_decrypts=\(coldDecrypts)")
        coldReader.close()

        let disk = VaultStore(inMemory: false, url: env.folder.appendingPathComponent("import.store"),
                              legacyRealmURL: env.folder.appendingPathComponent("no.realm"), defaults: env.defaults).start()
        try disk.saveVaultHeader(session.header)
        let repository = AccountRepository(storage: disk)
        var decrypts = 0
        repository.didDecrypt = { decrypts += $0 }
        var published = false
        repository.bind(session) { published = true }
        try await repository.refresh()
        let codes = CodesListModel(clock: SystemClock())
        codes.setActive(true)
        let editor = AccountEditorModel(repository: repository, codes: codes)
        let before = disk.accountGeneration
        let importStart = ProcessInfo.processInfo.systemUptime
        try editor.commitImport(editor.previewImport(items))
        XCTAssertTrue(published)
        let repeated = try editor.previewImport(items)
        XCTAssertEqual(repeated.skipped, items.count)
        XCTAssertEqual(decrypts, 0)
        let elapsed = ProcessInfo.processInfo.systemUptime - importStart
        var usage = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &usage), 0)
        XCTAssertEqual(try disk.accounts().count, items.count)
        XCTAssertEqual(repository.lastAccounts.count, items.count)
        XCTAssertEqual(disk.accountGeneration - before, 1)
        print("OPEN2FA_PROFILE import_seconds=\(elapsed) import_save_count=\(disk.accountGeneration - before) import_decrypts=\(decrypts) peak_rss_bytes=\(usage.ru_maxrss)")
        let beforeMove = disk.accountGeneration
        try editor.move(idsInOrder: items.reversed().map(\.id))
        XCTAssertEqual(disk.accountGeneration - beforeMove, 1)
        XCTAssertEqual(repository.lastAccounts.first?.id, items.last?.id)
        XCTAssertEqual(decrypts, 0)
        repository.close()
    }
}
