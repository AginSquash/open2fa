//
//  StorageService.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 22.04.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation
import RealmSwift
import IceCream

struct AccountBlobUpdate {
    let id: String
    let iv: Data
    let accountData: Data
    let cipherVersion: Int
}

enum RealmBootstrap {
    static func migrate(_ migration: Migration, _ oldSchemaVersion: UInt64) {
        if oldSchemaVersion < 1 {
            migration.enumerateObjects(ofType: AccountObject.className()) { _, newObject in
                newObject?["cipherVersion"] = 1
            }
        }
        // 2: VaultHeaderObject added, VaultMigrationWrap (never released) dropped.
    }

    static func configuration(inMemory: Bool) -> Realm.Configuration {
        let memory = inMemory || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        if memory {
            return Realm.Configuration(
                inMemoryIdentifier: "inMemory",
                schemaVersion: 2,
                migrationBlock: migrate
            )
        }
        return Realm.Configuration(schemaVersion: 2, migrationBlock: migrate)
    }

    static func installDefault() {
        Realm.Configuration.defaultConfiguration = configuration(inMemory: false)
    }
}

@MainActor
final class StorageService {

    public let realm: Realm?
    public static let shared = StorageService()

    init(inMemory: Bool = false) {
        RealmBootstrap.installDefault()
        let configuration = inMemory ? RealmBootstrap.configuration(inMemory: true) : Realm.Configuration.defaultConfiguration
        self.realm = try? Realm(configuration: configuration)
    }

    func saveOrUpdateObject(object: Object) throws {
        guard let storage = realm else { return }
        storage.writeAsync {
            storage.add(object, update: .all)
        }
    }

    func saveOrUpdateAllObjects(objects: [Object]) throws {
        guard let storage = realm else { return }
        try storage.write {
            storage.add(objects, update: .all)
        }
    }

    func deleteObject(object: Object) throws {
        guard let storage = realm else { return }
        try storage.write {
            Self.markDeleted(object)
        }
    }

    func deleteObjectWithId<T: Object>(type: T.Type, id: String) throws {
        guard let storage = realm else { return }
        try storage.write {
            guard let object = storage.object(ofType: T.self, forPrimaryKey: id) else { return }
            Self.markDeleted(object)
        }
    }

    func fetch<T: Object>(by type: T.Type) -> [T] {
        guard let storage = realm else { return [] }
        return storage.objects(T.self).toArray()
    }

    func hasLiveCiphertext() -> Bool {
        guard let storage = realm else { return false }
        return storage.objects(AccountObject.self).contains { object in
            !object.isDeleted && object.account_data?.isEmpty == false
        }
    }

    func account(id: String) -> AccountObject? {
        realm?.object(ofType: AccountObject.self, forPrimaryKey: id)
    }

    // MARK: Vault header

    func vaultHeader() -> VaultHeader? {
        guard let object = realm?.object(ofType: VaultHeaderObject.self, forPrimaryKey: VaultHeaderObject.singletonID),
              let header = try? JSONDecoder().decode(VaultHeader.self, from: object.payload),
              header.isSupported else { return nil }
        return header
    }

    func saveVaultHeader(_ header: VaultHeader) throws {
        guard let storage = realm else { throw VaultUnlockError.cryptoFailure }
        let payload = try JSONEncoder().encode(header)
        try storage.write {
            let object = VaultHeaderObject()
            object.payload = payload
            storage.add(object, update: .all)
        }
    }

    func deleteVaultHeader() throws {
        guard let storage = realm else { return }
        try storage.write {
            if let object = storage.object(ofType: VaultHeaderObject.self, forPrimaryKey: VaultHeaderObject.singletonID) {
                storage.delete(object)
            }
        }
    }

    /// Records and header change in one Realm transaction, so a crash cannot leave them out of step.
    func commitMigration(updates: [AccountBlobUpdate], header: VaultHeader) throws {
        guard let storage = realm else { throw VaultUnlockError.cryptoFailure }
        let payload = try JSONEncoder().encode(header)
        try storage.write {
            for update in updates {
                guard let object = storage.object(ofType: AccountObject.self, forPrimaryKey: update.id) else { continue }
                object.iv = update.iv
                object.account_data = update.accountData
                object.cipherVersion = update.cipherVersion
            }
            for object in storage.objects(AccountObject.self).filter("isDeleted == true") {
                object.account_data = Data()
                object.iv = Data()
            }
            let headerObject = VaultHeaderObject()
            headerObject.payload = payload
            storage.add(headerObject, update: .all)
        }
    }

    /// Re-encrypts records that still carry v1 ciphertext (pushed by an old client after the upgrade).
    func applyUpdates(_ updates: [AccountBlobUpdate]) throws {
        guard let storage = realm, !updates.isEmpty else { return }
        try storage.write {
            for update in updates {
                guard let object = storage.object(ofType: AccountObject.self, forPrimaryKey: update.id),
                      !object.isDeleted else { continue }
                object.iv = update.iv
                object.account_data = update.accountData
                object.cipherVersion = update.cipherVersion
            }
        }
    }

    private static func markDeleted(_ object: Object) {
        if let account = object as? AccountObject {
            account.account_data = Data()
            account.iv = Data()
            account.isDeleted = true
            return
        }
        if var deletable = object as? CKSafeDelete {
            deletable.isDeleted = true
        } else {
            object.realm?.delete(object)
        }
    }
}

extension Results {
    func toArray() -> [Element] {
        .init(self)
    }
}
