import Foundation

/// Encrypted account row. The plaintext secret never lives in this struct.
struct AccountRecord: Equatable, Sendable, Identifiable {
    var id: String
    var iv: Data
    var accountData: Data
    var cipherVersion: Int
    var isDeleted: Bool
    /// Unencrypted, used only for last-writer-wins. Not a secret.
    var modifiedAt: Date
    /// CloudKit system fields (change tag), so the next save is an update.
    var systemFields: Data?
    var needsSync: Bool

    init(id: String, iv: Data, accountData: Data, cipherVersion: Int, isDeleted: Bool,
         modifiedAt: Date = .distantPast, systemFields: Data? = nil, needsSync: Bool = false) {
        self.id = id
        self.iv = iv
        self.accountData = accountData
        self.cipherVersion = cipherVersion
        self.isDeleted = isDeleted
        self.modifiedAt = modifiedAt
        self.systemFields = systemFields
        self.needsSync = needsSync
    }

    var isLive: Bool { !isDeleted && !accountData.isEmpty }
}
