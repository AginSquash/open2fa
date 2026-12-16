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
            return String(localized: "The vault is locked")
        case .incorrectSecret:
            return String(localized: "Incorrect secret")
        case .notEnoughSpace:
            return String(localized: "Not enough space to save changes. Free up space and try again.")
        case .cannotEncrypt:
            return String(localized: "Cannot encrypt")
        case .emptyName:
            return String(localized: "Name cannot be empty")
        case .changed:
            return String(localized: "The account changed. Reopen it to review the latest version.")
        case .notFound:
            return String(localized: "Account not found")
        case .counterExhausted:
            return String(localized: "The HOTP counter has reached its limit. There is no next code.")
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
            return String(localized: "This backup version is not supported.")
        case .tooLarge:
            return String(localized: "This backup exceeds the 32 MB limit.")
        case .importChanged:
            return String(localized: "The vault changed. Review the import again.")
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
