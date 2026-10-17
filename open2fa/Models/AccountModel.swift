//
//  AccountModel.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 22.04.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation
import RealmSwift
import IceCream

// MARK: - AccountObject
class AccountObject: Object {
    @Persisted(primaryKey: true) var id = NSUUID().uuidString
    @Persisted var iv: Data
    @Persisted var account_data: Data?
    /// 1 = CryptoSwift GCM under the v1 key, 2 = CryptoKit GCM under the DEK, AAD = record id.
    @Persisted var cipherVersion: Int = 1
    
    /// IceCream safe delete
    @Persisted var isDeleted = false
}

extension AccountObject {
    convenience init(_ dto: AccountData, cm: CryptoService) {
        self.init()
        self.id = dto.id
        self.cipherVersion = KDFParams.current.cipherVersion
        guard let encoded = try? JSONEncoder().encode(dto),
              let sealed = try? cm.encrypt(plaintext: encoded, aad: Data(dto.id.utf8)) else {
            self.iv = Data()
            self.account_data = nil
            return
        }
        self.iv = sealed.iv
        self.account_data = sealed.ciphertext
    }
}

extension AccountObject: CKSafeDelete & CKRecordConvertible & CKRecordRecoverable { }

protocol CKSafeDelete {
    var isDeleted: Bool { get set }
}
