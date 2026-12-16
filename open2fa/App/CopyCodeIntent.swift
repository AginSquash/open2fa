import AppIntents
import Foundation

struct ShortcutAccount: AppEntity {
    let id: String
    static let defaultQuery = ShortcutAccountQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)") }
}

struct ShortcutAccountQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [ShortcutAccount] {
        Dependencies.live.bootstrap()
        let available = Set(try Dependencies.live.storage.liveAccountIDs())
        return identifiers.filter(available.contains).map(ShortcutAccount.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [ShortcutAccount] {
        Dependencies.live.bootstrap()
        return try Dependencies.live.storage.liveAccountIDs().sorted().map(ShortcutAccount.init)
    }
}

extension CopyCodeIntent {
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let dependencies = Dependencies.live
        guard let value = try await AccountReader.code(id: account.id, dependencies: dependencies, biometrics: dependencies.biometrics) else {
            throw AccountEditorError.notFound
        }
        SensitivePasteboard.copy(value.code, expires: value.expires)
        return .result(dialog: IntentDialog(L10n.Intent.copied))
    }
}

enum AccountReader {
    @MainActor
    static func code(id: String, dependencies: Dependencies, biometrics: any BiometricAuthenticating) async throws
        -> (code: String, expires: Date)? {
        dependencies.bootstrap()
        let context = try await biometrics.authenticatedContext()
        defer { context.invalidate() }
        let session = try dependencies.vault.session(using: context)
        guard let row = try dependencies.storage.account(id: id), row.isLive else { return nil }
        let crypto = CryptoService(key: session.dek, legacyKey: session.legacyKey)
        defer { crypto.wipe() }
        guard let account = AccountData(record: row, cm: crypto) else { throw VaultUnlockError.incompleteVault }
        let now = dependencies.clock.now()
        guard let code = account.code(at: now) else { throw AccountEditorError.incorrectSecret }
        guard let expiry = SensitivePasteboard.expiration(for: account.type, step: account.counter(at: now),
                                                           period: account.effectivePeriod, at: now) else { return nil }
        return (code, expiry)
    }
}
