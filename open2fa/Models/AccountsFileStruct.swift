//
//  AccountsFileStruct.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 01.05.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation

/// Backup key derivation, independent of the vault header.
struct ExportKDF: Codable, Equatable {
    let iterations: Int
    /// base64
    let salt: String
}

struct AccountsFileStruct: Codable {
    let core_version: String
    /// 7.0.0 and early 8.0.0 files. Absent in current exports.
    let publicEncryptData: PublicEncryptData?
    let exportKDF: ExportKDF?
    let iv: [UInt8]
    let accounts: Data?
    /// Absent in v7 files. Those blobs are CryptoSwift GCM.
    let accountsCipherVersion: Int?

    init(exportKDF: ExportKDF, iv: [UInt8], accounts: Data) {
        self.core_version = "8.0.0"
        self.publicEncryptData = nil
        self.exportKDF = exportKDF
        self.iv = iv
        self.accounts = accounts
        self.accountsCipherVersion = KDFParams.current.cipherVersion
    }
}
