import Foundation
import GAuthDecrypt

struct GAuthImportResult: Equatable {
    var imported: Int
    var skipped: Int
    var failed: Int

    var summary: String {
        var lines = [String(format: String(localized: "Imported %d accounts"), imported)]
        if skipped > 0 {
            lines.append(String(format: String(localized: "Skipped %d duplicate accounts"), skipped))
        }
        if failed > 0 {
            lines.append(String(localized: "Could not import the Google Authenticator QR code."))
        }
        return lines.joined(separator: "\n")
    }
}

struct ImportPreview: Identifiable {
    let id = UUID()
    let plan: ImportPlan
    let baseline: [AccountRecord]
    var added: [AccountData] { plan.added }
    var skipped: Int { plan.skipped }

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
        let (order, overflow) = (codes.accountData.map(\.sortOrder).max() ?? -1).addingReportingOverflow(1)
        guard !overflow else { throw OTPAuthURL.ParseError.invalidParameter("order") }
        let account = AccountData(type: type, name: name, issuer: issuer, secret: decoded, counter: counter,
                                  digits: digits, period: period, algorithm: algorithm,
                                  sortOrder: order, tags: tags, steam: steam)
        try account.validateOTP()
        do { try repository.add(account) } catch { throw AccountEditorError.cannotEncrypt }
        publish()
    }

    func edit(_ account: AccountData) throws {
        if account.name.trimmingCharacters(in: .whitespaces).isEmpty { throw AccountEditorError.emptyName }
        var updated = account
        updated.modified_date = Date()
        try updated.validateOTP()
        do { try repository.update(updated) } catch { throw AccountEditorError.cannotEncrypt }
        publish()
    }

    func delete(id: String) throws {
        try repository.delete(id: id)
        publish()
    }

    func advanceHOTP(id: String) throws {
        guard var account = codes.accountData(id: id), account.type == .HOTP else { return }
        guard account.counter < UInt.max else { throw OTPAuthURL.ParseError.invalidParameter("counter") }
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
        do {
            let accounts = try Self.googleAccounts(from: gauthString)
            let preview = try previewImport(accounts)
            try commitImport(preview)
            return GAuthImportResult(imported: preview.added.count, skipped: accounts.count - preview.added.count, failed: 0)
        } catch {
            return GAuthImportResult(imported: 0, skipped: 0, failed: 1)
        }
    }

    private static func googleAccounts(from text: String) throws -> [AccountData] {
        guard var url = URLComponents(string: text), url.scheme?.lowercased() == "otpauth-migration",
              url.host?.lowercased() == "offline", url.path.isEmpty, url.user == nil,
              url.password == nil, url.port == nil, url.fragment == nil else { throw TransferError.wrongFormat }
        let parameters = (url.queryItems ?? []).filter { $0.name == "data" }
        guard parameters.count == 1, let value = parameters[0].value,
              let data = Data(base64Encoded: value), !data.isEmpty else { throw TransferError.wrongFormat }
        // The pinned decoder reads the first query item. Pass only the validated payload.
        url.scheme = "otpauth-migration"
        url.queryItems = [URLQueryItem(name: "data", value: data.base64EncodedString())]
        guard let canonical = url.string, let decoded = GAuthDecryptFrom(string: canonical) else { throw TransferError.wrongFormat }
        return try decoded.map { entry in
            let type: OTP_Type
            switch entry.type {
            case .hotp: type = .HOTP
            case .totp: type = .TOTP
            case .unspecified: throw TransferError.wrongFormat
            }
            let algorithm: OTPHashAlgorithm
            switch entry.algorithm {
            case .sha1: algorithm = .sha1
            case .sha256: algorithm = .sha256
            case .sha512: algorithm = .sha512
            case .md5, .unspecified: throw TransferError.wrongFormat
            }
            let digits: Int
            switch entry.digitsRawValue {
            case 0, 1: digits = 6
            case 2: digits = 8
            case 6...8: digits = entry.digitsRawValue
            default: throw TransferError.wrongFormat
            }
            guard let counter = UInt(exactly: entry.counter) else { throw TransferError.wrongFormat }
            return try OTPAuthURL(name: entry.name, issuer: entry.issuer, secret: entry.secret,
                                  digits: digits, algorithm: algorithm, type: type, counter: counter).account()
        }
    }

    func previewImport(_ incoming: [AccountData]) throws -> ImportPreview {
        try repository.previewImport(incoming)
    }

    func commitImport(_ preview: ImportPreview, confirmedUpdates: Set<String> = []) throws {
        let updates = preview.plan.updates.filter { confirmedUpdates.contains($0.id) }
        try repository.importAll(preview.added + updates, expectedImportRows: preview.baseline)
        if !preview.added.isEmpty || !updates.isEmpty { publish() }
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

}
