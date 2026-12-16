import Foundation

enum AccountEditorError: LocalizedError {
    case locked
    case incorrectSecret
    case cannotEncrypt
    case notEnoughSpace
    case emptyName
    case notFound
    case changed
    case counterExhausted

    var errorDescription: String? {
        switch self {
        case .locked:
            return L10n.Vault.locked
        case .incorrectSecret:
            return L10n.Account.incorrectSecret
        case .notEnoughSpace:
            return L10n.Vault.insufficientSpace
        case .cannotEncrypt:
            return L10n.Vault.encryptionFailed
        case .emptyName:
            return L10n.Account.emptyName
        case .changed:
            return L10n.Account.changed
        case .notFound:
            return L10n.Account.notFound
        case .counterExhausted:
            return L10n.Account.counterLimit
        }
    }
}

enum TransferError: LocalizedError {
    case unsupportedVersion
    case tooLarge
    case importChanged
    case readFailed
    case wrongPassword
    case wrongFormat
    case cannotEncode
    case nothingToImport

    var errorDescription: String? {
        switch self {
        case .unsupportedVersion:
            return L10n.Backup.unsupportedVersion
        case .tooLarge:
            return L10n.Backup.tooLarge
        case .importChanged:
            return L10n.Backup.vaultChanged
        case .readFailed:
            return L10n.Backup.unreadableFile
        case .wrongPassword:
            return L10n.Backup.wrongPassword
        case .wrongFormat:
            return L10n.Backup.invalidFile
        case .cannotEncode:
            return L10n.Backup.encodingFailed
        case .nothingToImport:
            return L10n.Backup.nothingToImport
        }
    }
}
