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
    private static let objectRecordName: String = "AccountObject"

    static func checkAccountStatus() async throws -> CKAccountStatus {
        try await CKContainer.default().accountStatus()
    }
    
    static func save(_ record: CKRecord) async throws {
        try await CKContainer.default().privateCloudDatabase.save(record)
    }
    
    static func fetchRecords(recordType: String, zoneID: CKRecordZone.ID? = nil,
                                     allowMissingType: Bool = false) async throws -> [CKRecord] {
        let query = CKQuery(recordType: recordType, predicate: NSPredicate(value: true))
        let first: RecordPage<CKQueryOperation.Cursor>
        do {
            first = try await database.records(matching: query, inZoneWith: zoneID)
        } catch let error as CKError where allowMissingType && error.code == .unknownItem {
            return []
        }
        return try await collectRecords(first: first) { cursor in
            try await database.records(continuingMatchFrom: cursor)
        }
    }

    typealias RecordPage<Cursor> = (matchResults: [(CKRecord.ID, Result<CKRecord, Error>)], queryCursor: Cursor?)

    static func collectRecords<Cursor>(first: RecordPage<Cursor>,
                                       next: (Cursor) async throws -> RecordPage<Cursor>) async throws -> [CKRecord] {
        var page = first
        var records: [CKRecord] = []
        while true {
            records += try page.matchResults.map { try $0.1.get() }
            guard let cursor = page.queryCursor else { return records }
            page = try await next(cursor)
        }
    }

    static func hasCloudAccounts() async throws -> Bool {
        let query = CKQuery(recordType: objectRecordName, predicate: NSPredicate(value: true))
        do {
            let page = try await database.records(matching: query, inZoneWith: AccountCloudRecord.zoneID,
                                                  desiredKeys: [], resultsLimit: 1)
            if let first = page.matchResults.first {
                _ = try first.1.get()
                return true
            }
            return page.queryCursor != nil
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .unknownItem {
            return false
        }
    }

    // MARK: - PublicEncryptData CRD

    static func fetchPublicEncryptData() async throws -> [PublicEncryptData] {
        let records = try await fetchRecords(recordType: PublicEncryptData.RecordKeys.type.rawValue, allowMissingType: true)
        return try records.map { record in
            guard let metadata = PublicEncryptData(from: record) else { throw VaultUnlockError.needsRecovery }
            return metadata
        }
    }

    // MARK: - VaultHeader (single record, fixed name)

    static var headerID: CKRecord.ID { CKRecord.ID(recordName: VaultHeader.recordName) }
    static var database: CKDatabase { CKContainer.default().privateCloudDatabase }

    /// nil = no header in iCloud. Throws on network / account errors, so callers can tell "absent" from "unreachable".
    static func fetchVaultHeader() async throws -> VaultHeader? {
        do {
            let record = try await database.record(for: headerID)
            if let marker = CloudHeadMarker.decode(record) {
                guard marker.finished else { throw VaultUnlockError.headerConflict }
                return nil
            }
            return try checkedHeader(record)
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    static func checkedHeader(_ record: CKRecord) throws -> VaultHeader {
        guard record.recordType == VaultHeader.recordType, record.recordID == headerID,
              let header = VaultHeader(record: record) else { throw VaultUnlockError.needsRecovery }
        return header
    }

    /// Creates the header if none exists. Returns whichever header is in iCloud afterwards: ours, or the one another device saved first.
    static func claimVaultHeader(_ header: VaultHeader) async throws -> VaultHeader {
        if let existing = try await fetchVaultHeader() { return existing }
        let existing: CKRecord?
        do { existing = try await database.record(for: headerID) }
        catch let error as CKError where error.code == .unknownItem { existing = nil }
        if let existing {
            if let marker = CloudHeadMarker.decode(existing) {
                guard marker.finished else { throw VaultUnlockError.headerConflict }
            } else {
                return try checkedHeader(existing)
            }
        }
        let record = existing ?? CKRecord(recordType: VaultHeader.recordType, recordID: headerID)
        try header.fill(record)
        do {
            let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged)
            guard let saved = result.saveResults[record.recordID] else { throw CKError(.internalError) }
            return try checkedHeader(saved.get())
        } catch let error as CKError where error.code == .serverRecordChanged {
            guard let winner = try await fetchVaultHeader() else { throw error }
            return winner
        }
    }

    /// Replaces the header (password change). Fails with `headerConflict` if another device saved in between.
    static func pushVaultHeader(_ header: VaultHeader, replacing expected: VaultHeader, verifyBinding: () async throws -> Void) async throws {
        let record: CKRecord
        do {
            record = try await database.record(for: headerID)
        } catch let error as CKError where error.code == .unknownItem {
            throw VaultUnlockError.headerConflict
        }
        try await verifyBinding()
        guard try checkedHeader(record) == expected else { throw VaultUnlockError.headerConflict }
        try header.fill(record)
        do {
            let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged)
            guard let saved = result.saveResults[record.recordID] else { throw CKError(.internalError) }
            _ = try saved.get()
        } catch let error as CKError where error.code == .serverRecordChanged {
            throw VaultUnlockError.headerConflict
        }
    }

    static func deleteAllPublicEncryptData() async throws {
        let records = try await fetchRecords(recordType: PublicEncryptData.RecordKeys.type.rawValue, allowMissingType: true)
        try await deleteRecords(records)
    }

    static func deleteLegacyVaultRecords(for header: VaultHeader, legacyKey: Data) async throws {
        let records = try await fetchRecords(recordType: PublicEncryptData.RecordKeys.type.rawValue, allowMissingType: true)
        let crypto = CryptoService(legacyKey: legacyKey)
        defer { crypto.wipe() }
        let matching = records.filter { PublicEncryptData(from: $0)?.canRecover(with: crypto) == true }
        try await deleteRecords(matching, expectedHeader: header)
    }

    private static func deleteRecords(_ records: [CKRecord], expectedHeader: VaultHeader? = nil) async throws {
        let batchSize = 200
        for start in stride(from: 0, to: records.count, by: batchSize) {
            if let expectedHeader {
                guard try await fetchVaultHeader() == expectedHeader else { throw VaultUnlockError.headerConflict }
            }
            let ids = records[start..<min(start + batchSize, records.count)].map(\.recordID)
            let result = try await database.modifyRecords(saving: [], deleting: ids, atomically: false)
            for id in ids {
                guard let outcome = result.deleteResults[id] else { throw CKError(.internalError) }
                do {
                    try outcome.get()
                } catch let error as CKError where error.code == .unknownItem {
                    continue
                }
            }
        }
    }
}

protocol CloudGateway: ReplacementGateway, AnyObject, Sendable {
    func accountIdentifier() async throws -> String
    func checkAccountStatus() async throws -> CKAccountStatus
    func hasCloudAccounts() async throws -> Bool
    func accountSnapshot() async throws -> [CKRecord]
    func currentRecord(id: String) async throws -> CKRecord?
    func fetchVaultHeader() async throws -> VaultHeader?
    func claimVaultHeader(_ header: VaultHeader) async throws -> VaultHeader
    func pushVaultHeader(_ header: VaultHeader, replacing expected: VaultHeader, binding: CloudBinding?) async throws
    func fetchPublicEncryptData() async throws -> [PublicEncryptData]
    /// v1 `PublicEncryptData` records only; the v2 header stays.
    func deleteLegacyVaultRecords(for header: VaultHeader, legacyKey: Data) async throws
}

final class LiveCloudGateway: CloudGateway, @unchecked Sendable {
    func accountIdentifier() async throws -> String {
        try await CKContainer.default().userRecordID().recordName
    }

    /// A saved CKSyncEngine cursor is not proof of an empty zone. Read every page once
    /// when attaching a store to a new scope, independently of incremental delivery.
    func accountSnapshot() async throws -> [CKRecord] {
        var token: CKServerChangeToken?
        var rows: [CKRecord.ID: CKRecord] = [:]
        do {
            repeat {
                let page = try await CloudKitService.database.recordZoneChanges(inZoneWith: AccountCloudRecord.zoneID, since: token)
                for (id, result) in page.modificationResultsByID where id != CloudFenceState.recordID {
                    let record = try result.get().record
                    if record.recordType == AccountCloudRecord.recordType { rows[id] = record }
                }
                for deletion in page.deletions { rows[deletion.recordID] = nil }
                token = page.changeToken
                if !page.moreComing { return Array(rows.values) }
            } while true
        } catch let error as CKError where error.code == .zoneNotFound && token == nil { return [] }
    }

    func currentRecord(id: String) async throws -> CKRecord? {
        do { return try await CloudKitService.database.record(for: AccountCloudRecord.recordID(id)) }
        catch let error as CKError where error.code == .unknownItem { return nil }
    }

    func hasCloudAccounts() async throws -> Bool {
        try await CloudKitService.hasCloudAccounts()
    }

    func checkAccountStatus() async throws -> CKAccountStatus {
        try await CloudKitService.checkAccountStatus()
    }

    func fetchVaultHeader() async throws -> VaultHeader? {
        try await CloudKitService.fetchVaultHeader()
    }

    func claimVaultHeader(_ header: VaultHeader) async throws -> VaultHeader {
        try await CloudKitService.claimVaultHeader(header)
    }

    func pushVaultHeader(_ header: VaultHeader, replacing expected: VaultHeader, binding: CloudBinding?) async throws {
        try await CloudKitService.pushVaultHeader(header, replacing: expected) {
            if let binding {
                guard try await self.activeGeneration(account: binding.accountID, vaultID: binding.vaultID) == binding.generation else {
                    throw VaultUnlockError.headerConflict
                }
            }
        }
    }

    func fetchPublicEncryptData() async throws -> [PublicEncryptData] {
        try await CloudKitService.fetchPublicEncryptData()
    }

    func deleteLegacyVaultRecords(for header: VaultHeader, legacyKey: Data) async throws {
        try await CloudKitService.deleteLegacyVaultRecords(for: header, legacyKey: legacyKey)
    }
}

#if DEBUG
final class InMemoryCloudGateway: CloudGateway, @unchecked Sendable {
    let lock = NSLock()
    var fence = CloudFenceState()
    var headMarker: CloudHeadMarker?
    var replacementRows: [String: AccountRecord] = [:]
    var afterHeadReservation: (@MainActor @Sendable () async throws -> Void)?
    var beforeReserve: (@MainActor @Sendable () async -> Void)?
    var beforeHeaderRead: (@MainActor @Sendable () async -> Void)?
    var beforeHeaderReply: (@MainActor @Sendable () async throws -> Void)?
    var replacementHook: (@MainActor @Sendable (CloudReplacement.Phase) async throws -> Void)?
    var header: VaultHeader?
    var publicData: [PublicEncryptData] = []
    var accountStatus: CKAccountStatus = .available
    var accountStatusResponses: [CKAccountStatus] = []
    var accountID = "test-account"
    var hasAccounts = false

    func accountSnapshot() async throws -> [CKRecord] {
        try throwIfNeeded()
        return lock.withLock { replacementRows.values.map(AccountCloudRecord.makeRecord) }
    }

    func currentRecord(id: String) async throws -> CKRecord? {
        try throwIfNeeded()
        return lock.withLock { replacementRows[id].map(AccountCloudRecord.makeRecord) }
    }

    func hasCloudAccounts() async throws -> Bool {
        try throwIfNeeded()
        return lock.withLock { hasAccounts }
    }
    /// When set, every method throws it before touching state.
    var error: Error?
    /// Simulates another device winning the create after our initial read of an empty cloud.
    var competingClaim: VaultHeader?
    /// Simulates another device publishing a revision between a read and a conditional update.
    var competingUpdate: VaultHeader?
    private(set) var claimCount = 0
    private(set) var pushCount = 0
    var deleteAccountsCount = 0
    var deleteMetadataCount = 0
    private(set) var deleteLegacyCount = 0

    func accountIdentifier() async throws -> String {
        try throwIfNeeded()
        return try lock.withLock {
            guard accountStatus == .available else { throw VaultUnlockError.cloudUnavailable }
            return accountID
        }
    }

    func checkAccountStatus() async throws -> CKAccountStatus {
        try throwIfNeeded()
        return lock.withLock {
            if !accountStatusResponses.isEmpty { accountStatus = accountStatusResponses.removeFirst() }
            return accountStatus
        }
    }

    func fetchVaultHeader() async throws -> VaultHeader? {
        await beforeHeaderRead?()
        try throwIfNeeded()
        return try lock.withLock {
            if headMarker?.finished == false { throw VaultUnlockError.headerConflict }
            return header
        }
    }

    func claimVaultHeader(_ header: VaultHeader) async throws -> VaultHeader {
        try throwIfNeeded()
        return try lock.withLock {
            guard headMarker?.finished != false else { throw VaultUnlockError.headerConflict }
            headMarker = nil
            claimCount += 1
            if let existing = self.header { return existing }
            let winner = competingClaim ?? header
            self.header = winner
            return winner
        }
    }

    func pushVaultHeader(_ header: VaultHeader, replacing expected: VaultHeader, binding: CloudBinding?) async throws {
        try throwIfNeeded()
        try lock.withLock {
            if let binding {
                guard binding.accountID == accountID, fence.owner == nil, fence.generation == binding.generation,
                      fence.vaultID == nil || fence.vaultID == binding.vaultID else { throw VaultUnlockError.headerConflict }
            }
            pushCount += 1
            if let competingUpdate {
                self.header = competingUpdate
                self.competingUpdate = nil
            }
            guard headMarker == nil, self.header == expected else { throw VaultUnlockError.headerConflict }
            self.header = header
        }
        try await beforeHeaderReply?()
    }

    func fetchPublicEncryptData() async throws -> [PublicEncryptData] {
        try throwIfNeeded()
        return lock.withLock { publicData }
    }

    func deleteLegacyVaultRecords(for header: VaultHeader, legacyKey: Data) async throws {
        try throwIfNeeded()
        let crypto = CryptoService(legacyKey: legacyKey)
        defer { crypto.wipe() }
        try lock.withLock {
            guard self.header == header else { throw VaultUnlockError.headerConflict }
            deleteLegacyCount += 1
            publicData.removeAll { $0.canRecover(with: crypto) }
        }
    }

    func throwIfNeeded() throws {
        try lock.withLock {
            if let error { throw error }
        }
    }
}
#endif
