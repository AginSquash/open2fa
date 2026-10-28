//
//  CloudService.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 27.04.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import Foundation
import CloudKit

class CloudKitService {
    private static let accountObjectZoneName: String = "AccountObjectsZone"
    private static let objectRecordName: String = "AccountObject"

    static func checkAccountStatus() async throws -> CKAccountStatus {
        try await CKContainer.default().accountStatus()
    }
    
    static func save(_ record: CKRecord) async throws {
        try await CKContainer.default().privateCloudDatabase.save(record)
    }
    
    static private func fecth(recordType: String, zoneID: CKRecordZone.ID? = nil) async throws -> [CKRecord] {
        let query = CKQuery(recordType: recordType, predicate: NSPredicate(value: true))
        let result = try await CKContainer.default().privateCloudDatabase.records(matching: query, inZoneWith: zoneID, desiredKeys: nil)
        return result.matchResults.compactMap({ try? $0.1.get() })
    }
    
    static func deleteAllAccounts() async throws {
        let zone = CKRecordZone(zoneName: accountObjectZoneName)
        let records = try await fecth(recordType: objectRecordName, zoneID: zone.zoneID)
        let ids = records.map { $0.recordID }
        _ = try await CKContainer.default().privateCloudDatabase.modifyRecords(saving: [], deleting: ids)
    }
    
    // MARK: - PublicEncryptData CRD
    static func fetchPublicEncryptData() async throws -> [PublicEncryptData] {
        let records = try await self.fecth(recordType: PublicEncryptData.RecordKeys.type.rawValue)
        return records.compactMap(PublicEncryptData.init)
    }
    
    // MARK: - VaultHeader (single record, fixed name)

    private static var headerID: CKRecord.ID { CKRecord.ID(recordName: VaultHeader.recordName) }
    private static var database: CKDatabase { CKContainer.default().privateCloudDatabase }

    /// nil = no header in iCloud. Throws on network / account errors, so callers can tell "absent" from "unreachable".
    static func fetchVaultHeader() async throws -> VaultHeader? {
        do {
            let record = try await database.record(for: headerID)
            return VaultHeader(record: record)
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    /// Creates the header if none exists. Returns whichever header is in iCloud afterwards: ours, or the one another device saved first.
    static func claimVaultHeader(_ header: VaultHeader) async throws -> VaultHeader {
        if let existing = try await fetchVaultHeader() { return existing }
        let record = CKRecord(recordType: VaultHeader.recordType, recordID: headerID)
        try header.fill(record)
        do {
            let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged)
            if case .failure(let error)? = result.saveResults[record.recordID] { throw error }
            return header
        } catch let error as CKError where error.code == .serverRecordChanged {
            guard let winner = try await fetchVaultHeader() else { throw error }
            return winner
        }
    }

    /// Replaces the header (password change). Fails with `headerConflict` if another device saved in between.
    static func pushVaultHeader(_ header: VaultHeader) async throws {
        let record: CKRecord
        do {
            record = try await database.record(for: headerID)
        } catch let error as CKError where error.code == .unknownItem {
            record = CKRecord(recordType: VaultHeader.recordType, recordID: headerID)
        }
        if let current = VaultHeader(record: record), current.revision >= header.revision {
            throw VaultUnlockError.headerConflict
        }
        try header.fill(record)
        do {
            let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged)
            if case .failure(let error)? = result.saveResults[record.recordID] { throw error }
        } catch let error as CKError where error.code == .serverRecordChanged {
            throw VaultUnlockError.headerConflict
        }
    }

    static func deleteVaultHeader() async throws {
        do {
            _ = try await database.deleteRecord(withID: headerID)
        } catch let error as CKError where error.code == .unknownItem {
            return
        }
    }

    /// Header plus any v1 `PublicEncryptData` record.
    static func deleteAllVaultMetadata() async throws {
        try await deleteVaultHeader()
        try await deleteAllPublicEncryptData()
    }

    static func deleteAllPublicEncryptData() async throws {
        let records = try await self.fecth(recordType:  PublicEncryptData.RecordKeys.type.rawValue)
        let ids = records.map { $0.recordID }
        _ = try await CKContainer.default().privateCloudDatabase.modifyRecords(saving: [], deleting: ids)
    }
}

protocol CloudGateway: AnyObject, Sendable {
    func checkAccountStatus() async throws -> CKAccountStatus
    func fetchVaultHeader() async throws -> VaultHeader?
    func claimVaultHeader(_ header: VaultHeader) async throws -> VaultHeader
    func pushVaultHeader(_ header: VaultHeader) async throws
    func fetchPublicEncryptData() async throws -> [PublicEncryptData]
    func deleteAllAccounts() async throws
    func deleteAllVaultMetadata() async throws
}

final class LiveCloudGateway: CloudGateway, @unchecked Sendable {
    func checkAccountStatus() async throws -> CKAccountStatus {
        try await CloudKitService.checkAccountStatus()
    }

    func fetchVaultHeader() async throws -> VaultHeader? {
        try await CloudKitService.fetchVaultHeader()
    }

    func claimVaultHeader(_ header: VaultHeader) async throws -> VaultHeader {
        try await CloudKitService.claimVaultHeader(header)
    }

    func pushVaultHeader(_ header: VaultHeader) async throws {
        try await CloudKitService.pushVaultHeader(header)
    }

    func fetchPublicEncryptData() async throws -> [PublicEncryptData] {
        try await CloudKitService.fetchPublicEncryptData()
    }

    func deleteAllAccounts() async throws {
        try await CloudKitService.deleteAllAccounts()
    }

    func deleteAllVaultMetadata() async throws {
        try await CloudKitService.deleteAllVaultMetadata()
    }
}

#if DEBUG
final class InMemoryCloudGateway: CloudGateway, @unchecked Sendable {
    private let lock = NSLock()
    var header: VaultHeader?
    var publicData: [PublicEncryptData] = []
    var accountStatus: CKAccountStatus = .available
    /// When set, every method throws it before touching state.
    var error: Error?
    private(set) var claimCount = 0
    private(set) var pushCount = 0
    private(set) var deleteAccountsCount = 0
    private(set) var deleteMetadataCount = 0

    func checkAccountStatus() async throws -> CKAccountStatus {
        try throwIfNeeded()
        return lock.withLock { accountStatus }
    }

    func fetchVaultHeader() async throws -> VaultHeader? {
        try throwIfNeeded()
        return lock.withLock { header }
    }

    func claimVaultHeader(_ header: VaultHeader) async throws -> VaultHeader {
        try throwIfNeeded()
        return try lock.withLock {
            claimCount += 1
            if let existing = self.header { return existing }
            self.header = header
            return header
        }
    }

    func pushVaultHeader(_ header: VaultHeader) async throws {
        try throwIfNeeded()
        try lock.withLock {
            pushCount += 1
            if let current = self.header, current.revision >= header.revision {
                throw VaultUnlockError.headerConflict
            }
            self.header = header
        }
    }

    func fetchPublicEncryptData() async throws -> [PublicEncryptData] {
        try throwIfNeeded()
        return lock.withLock { publicData }
    }

    func deleteAllAccounts() async throws {
        try throwIfNeeded()
        lock.withLock { deleteAccountsCount += 1 }
    }

    func deleteAllVaultMetadata() async throws {
        try throwIfNeeded()
        lock.withLock {
            deleteMetadataCount += 1
            header = nil
            publicData = []
        }
    }

    private func throwIfNeeded() throws {
        try lock.withLock {
            if let error { throw error }
        }
    }
}
#endif
