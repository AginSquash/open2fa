import Foundation

enum AccountEditorError: LocalizedError {
    case locked
    case incorrectSecret
    case cannotEncrypt
    case emptyName
    case notFound

    var errorDescription: String? {
        switch self {
        case .locked:
            return String(localized: "The vault is locked")
        case .incorrectSecret:
            return String(localized: "Incorrect secret")
        case .cannotEncrypt:
            return String(localized: "Cannot encrypt")
        case .emptyName:
            return String(localized: "Name cannot be empty")
        case .notFound:
            return String(localized: "Account not found")
        }
    }
}

enum TransferError: LocalizedError {
    case readFailed
    case wrongPassword
    case wrongFormat
    case cannotEncode
    case nothingToImport

    var errorDescription: String? {
        switch self {
        case .readFailed:
            return String(localized: "Unable to read file")
        case .wrongPassword:
            return String(localized: "Wrong password")
        case .wrongFormat:
            return String(localized: "File is not in the correct format or is corrupted")
        case .cannotEncode:
            return String(localized: "Cannot encode Accounts")
        case .nothingToImport:
            return String(localized: "Nothing to import")
        }
    }
}
