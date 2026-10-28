import AppIntents
import Foundation

/// Copies one code after biometrics. The code goes to the pasteboard, not the dialog.
struct CopyCodeIntent: AppIntent {
    static var title: LocalizedStringResource { "Copy code" }
    static var description: IntentDescription { IntentDescription("Copy a one-time code after you authenticate.") }

    @Parameter(title: "Account")
    var accountName: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let code = try await AccountReader.code(named: accountName, dependencies: .live, biometrics: LiveBiometrics()) else {
            throw AccountEditorError.notFound
        }
        SensitivePasteboard.copy(code, lifetime: 30)
        return .result(dialog: "Copied")
    }
}

enum AccountReader {
    @MainActor
    static func code(named accountName: String, dependencies: Dependencies, biometrics: any BiometricAuthenticating) async throws -> String? {
        let context = try await biometrics.authenticatedContext()
        let session = try dependencies.vault.session(using: context)
        let repository = AccountRepository(storage: dependencies.storage)
        repository.resume(session)
        defer { repository.close() }
        let accounts = try await repository.liveAccounts()
        return accounts.first {
            $0.name.localizedStandardContains(accountName) || $0.issuer.localizedStandardContains(accountName)
        }?.code(at: Date())
    }
}

struct Open2FAShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CopyCodeIntent(), phrases: ["Copy a code in \(.applicationName)"],
                    shortTitle: "Copy code", systemImageName: "lock.shield")
    }
}
