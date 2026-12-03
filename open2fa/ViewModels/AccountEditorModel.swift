import Foundation
import GAuthDecrypt

struct GAuthImportResult: Equatable {
    var imported: Int
    var skippedHOTP: Int
    var failed: Int

    var summary: String {
        var lines = [String(format: String(localized: "Imported %d accounts"), imported)]
        if skippedHOTP > 0 {
            lines.append(String(format: String(localized: "Skipped %d HOTP accounts"), skippedHOTP))
        }
        if failed > 0 {
            lines.append(String(format: String(localized: "Failed to import %d accounts"), failed))
        }
        return lines.joined(separator: "\n")
    }
}

struct ImportPreview: Identifiable {
    let id = UUID()
    var added: [AccountData]
    var skipped: Int
}

@MainActor
@Observable
final class AccountEditorModel {
    private let repository: AccountRepository
    private let codes: CodesListModel

    init(repository: AccountRepository, codes: CodesListModel) {
        self.repository = repository
        self.codes = codes
    }

    func add(name: String, issuer: String, secret: String, digits: Int = 6, period: Int = 30,
             algorithm: OTPHashAlgorithm = .sha1, type: OTP_Type = .TOTP, counter: UInt = 0,
             steam: Bool = false, tags: [String] = []) throws {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { throw AccountEditorError.emptyName }
        guard let decoded = secret.base32DecodedData else { throw AccountEditorError.incorrectSecret }
        let order = (codes.accountData.map(\.sortOrder).max() ?? -1) + 1
        let account = AccountData(type: type, name: name, issuer: issuer, secret: decoded, counter: counter,
                                  digits: digits, period: max(period, 1), algorithm: algorithm,
                                  sortOrder: order, tags: tags, steam: steam)
        guard account.code(at: Date()) != nil else { throw AccountEditorError.incorrectSecret }
        do { try repository.add(account) } catch { throw AccountEditorError.cannotEncrypt }
        publish()
    }

    func edit(_ account: AccountData) throws {
        if account.name.trimmingCharacters(in: .whitespaces).isEmpty { throw AccountEditorError.emptyName }
        var updated = account
        updated.modified_date = Date()
        do { try repository.update(updated) } catch { throw AccountEditorError.cannotEncrypt }
        publish()
    }

    func delete(id: String) {
        try? repository.delete(id: id)
        publish()
    }

    func advanceHOTP(id: String) throws {
        guard var account = codes.accountData(id: id), account.type == .HOTP else { return }
        account.counter += 1
        account.modified_date = Date()
        try edit(account)
    }

    func setFavorite(id: String, _ favorite: Bool) throws {
        guard var account = codes.accountData(id: id) else { return }
        account.isFavorite = favorite
        account.modified_date = Date()
        try edit(account)
    }

    func move(idsInOrder: [String]) throws {
        let now = Date()
        let changes = idsInOrder.enumerated().compactMap { index, id -> AccountData? in
            guard var account = codes.accountData(id: id), account.sortOrder != index else { return nil }
            account.sortOrder = index
            account.modified_date = now
            return account
        }
        try repository.importAll(changes)
        publish()
    }

    func importFromGAuth(gauthString: String) -> GAuthImportResult {
        guard let decryptedAccounts = GAuthDecryptFrom(string: gauthString) else {
            return GAuthImportResult(imported: 0, skippedHOTP: 0, failed: 1)
        }
        var result = GAuthImportResult(imported: 0, skippedHOTP: 0, failed: 0)
        for decrypted in decryptedAccounts {
            let type: OTP_Type
            switch decrypted.type {
            case .hotp: type = .HOTP
            case .totp: type = .TOTP
            case .unspecified: result.failed += 1; continue
            }
            let algorithm: OTPHashAlgorithm
            switch decrypted.algorithm {
            case .sha1, .unspecified: algorithm = .sha1
            case .sha256: algorithm = .sha256
            case .sha512: algorithm = .sha512
            case .md5: result.failed += 1; continue
            }
            do {
                try add(name: decrypted.name, issuer: decrypted.issuer, secret: decrypted.secret,
                        digits: Self.googleDigitCount(decrypted.digitsRawValue), algorithm: algorithm,
                        type: type, counter: UInt(max(decrypted.counter, 0)))
                result.imported += 1
            } catch {
                result.failed += 1
            }
        }
        return result
    }

    /// Accounts that are not already in the vault (same secret, issuer and name).
    func previewImport(_ incoming: [AccountData]) -> ImportPreview {
        let existing = codes.accountData
        let added = incoming.filter { item in !existing.contains { $0.sameIdentity(as: item) } }
        return ImportPreview(added: added, skipped: incoming.count - added.count)
    }

    func commitImport(_ preview: ImportPreview) throws {
        guard !preview.added.isEmpty else { return }
        try repository.importAll(preview.added)
        publish()
    }

    private(set) var pendingReload: Task<Void, Never>?

    private func publish() {
        guard repository.activeSession != nil else { return }
        codes.apply(repository.lastAccounts, failed: repository.undecryptableCount)
        pendingReload = Task { await reload() }
    }

    private func reload() async {
        let generation = repository.generation
        do { try await repository.refresh() } catch { return }
        guard repository.generation == generation, repository.activeSession != nil else { return }
        codes.apply(repository.lastAccounts, failed: repository.undecryptableCount)
    }

    private static func googleDigitCount(_ raw: Int) -> Int {
        switch raw {
        case 2: return 8
        case 6, 7, 8: return raw
        default: return 6
        }
    }
}
