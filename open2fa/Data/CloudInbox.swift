import CloudKit
import CryptoKit
import Foundation
import SwiftData

/// Encrypted server input, including records this reader cannot interpret. A quarantined change
/// stays distinct from a later accepted edit; an acknowledgement never releases it for replay.
@Model
final class StoredCloudPacket {
    @Attribute(.unique) var token: String
    var scope: String
    var recordName: String
    var recordType: String
    var zoneName: String
    var zoneOwner: String
    var archive: Data?
    var sequence: Int64
    var reviewReason: String?

    // A postponed packet is still quarantined. Preserve its reason and keep
    // blocking uploads for this ID until the user actually resolves the conflict.
    static let postponedPrefix = "postponed:"
    var isPostponed: Bool {
        get { reviewReason?.hasPrefix(Self.postponedPrefix) == true }
        set {
            guard let reviewReason, newValue != isPostponed else { return }
            self.reviewReason = newValue ? Self.postponedPrefix + reviewReason :
                String(reviewReason.dropFirst(Self.postponedPrefix.count))
        }
    }

    // Older versions also staged changes from other zones in the private database.
    // A name alone is not enough to associate one of those packets with an account.
    var isAccountChange: Bool {
        recordType == AccountCloudRecord.recordType &&
        zoneName == AccountCloudRecord.zoneID.zoneName && zoneOwner == AccountCloudRecord.zoneID.ownerName &&
        recordName != CloudFenceState.recordID.recordName
    }

    init(scope: String, id: CKRecord.ID, type: String, changeTag: String?, archive: Data?, sequence: Int64) {
        self.scope = scope
        self.recordName = id.recordName
        self.recordType = type
        self.zoneName = id.zoneID.zoneName
        self.zoneOwner = id.zoneID.ownerName
        self.archive = archive
        self.sequence = sequence
        // CK's change tag identifies a particular modification. Synthetic or unsaved records
        // have no tag; bind their complete archive so two different inputs remain distinguishable.
        let fields = [scope, type, id.zoneID.ownerName, id.zoneID.zoneName, id.recordName, archive == nil ? "delete" : "modify", changeTag ?? ""]
        var hasher = SHA256()
        for field in fields {
            let bytes = Data(field.utf8)
            withUnsafeBytes(of: UInt64(bytes.count).bigEndian) { hasher.update(bufferPointer: $0) }
            hasher.update(data: bytes)
        }
        if changeTag == nil, let archive { hasher.update(data: archive) }
        token = Data(hasher.finalize()).base64EncodedString()
    }
}

@MainActor
@Observable
final class CloudInbox {
    private(set) var version: UInt64 = 0
    func didResolve() { version &+= 1 }
    let storage: VaultStore

    init(storage: VaultStore) {
        self.storage = storage
    }

    func receive(modifications: [CKRecord], deletions: [(id: CKRecord.ID, type: String)], scope: String,
                 session: VaultSession? = nil) throws {
        _ = try binding(scope: scope)
        let context = try storage.context()
        try Self.stage(modifications: modifications, deletions: deletions, scope: scope, in: context)
        try storage.checkCloudBatchWrite()
        try context.save()
        version &+= 1
        if let session { try drain(scope: scope, session: session) }
    }

    /// The initial cloud snapshot and binding can share a single transaction.
    static func stage(modifications: [CKRecord], deletions: [(id: CKRecord.ID, type: String)],
                      scope: String, in context: ModelContext) throws {
        var last = FetchDescriptor<StoredCloudPacket>(sortBy: [SortDescriptor(\.sequence, order: .reverse)])
        last.fetchLimit = 1
        var sequence = try context.fetch(last).first?.sequence ?? 0
        var seen = Set<String>()

        func insert(id: CKRecord.ID, type: String, tag: String?, archive: Data?) throws {
            guard sequence < Int64.max else { throw VaultStoreError.revisionExhausted }
            sequence += 1
            let packet = StoredCloudPacket(scope: scope, id: id, type: type, changeTag: tag, archive: archive, sequence: sequence)
            let token = packet.token
            var existing = FetchDescriptor<StoredCloudPacket>(predicate: #Predicate { $0.token == token })
            existing.fetchLimit = 1
            guard seen.insert(token).inserted, try context.fetch(existing).isEmpty else { return }
            context.insert(packet)
        }

        for record in modifications where AccountCloudRecord.isAccount(record.recordID, type: record.recordType) {
            let archive = try NSKeyedArchiver.archivedData(withRootObject: record, requiringSecureCoding: true)
            try insert(id: record.recordID, type: record.recordType, tag: record.recordChangeTag, archive: archive)
        }
        for deletion in deletions where AccountCloudRecord.isAccount(deletion.id, type: deletion.type) {
            try insert(id: deletion.id, type: deletion.type, tag: nil, archive: nil)
        }
    }

    func drain(scope: String, session: VaultSession) throws {
        try process(scope: scope, session: session, retry: nil)
    }

    /// Includes both locked input and disputed packets, even those from older app versions.
    func blockedIDs(scope: String) throws -> Set<String> {
        try accountIDs(matching: #Predicate { $0.scope == scope })
    }

    func awaitingDecryption(scope: String) throws -> Set<String> {
        try accountIDs(matching: #Predicate { $0.scope == scope && $0.reviewReason == nil })
    }

    private func accountIDs(matching predicate: Predicate<StoredCloudPacket>) throws -> Set<String> {
        var query = FetchDescriptor(predicate: predicate)
        query.propertiesToFetch = [\.recordName, \.recordType, \.zoneName, \.zoneOwner]
        return Set(try storage.context().fetch(query).filter(\.isAccountChange).map(\.recordName))
    }

    struct HeldPacket {
        let token: String
        let recordID: String
        let reason: String
        let isPostponed: Bool
    }

    func heldPackets(scope: String) throws -> [HeldPacket] {
        _ = version
        let descriptor = FetchDescriptor<StoredCloudPacket>(predicate: #Predicate { $0.scope == scope && $0.reviewReason != nil },
                                                            sortBy: [SortDescriptor(\.sequence)])
        return try storage.context().fetch(descriptor).filter(\.isAccountChange).compactMap { packet in
            packet.reviewReason.map {
                HeldPacket(token: packet.token, recordID: packet.recordName, reason: $0, isPostponed: packet.isPostponed)
            }
        }
    }

    /// Explicit re-evaluation for a quarantined packet. Regular unlocks drain only unprocessed input.
    func retry(packet token: String, scope: String, session: VaultSession) throws {
        try process(scope: scope, session: session, retry: token)
    }

    static func discard(scope: String, in context: ModelContext) throws {
        for packet in try context.fetch(FetchDescriptor<StoredCloudPacket>(predicate: #Predicate { $0.scope == scope })) {
            context.delete(packet)
        }
    }

    func binding(scope: String) throws -> CloudBinding {
        guard let binding = try storage.cloudBinding(), let header = try storage.vaultHeader(),
              binding.stateIdentifier == scope, binding.matches(header) else { throw VaultUnlockError.headerConflict }
        return binding
    }

    private struct Changes {
        var changedIDs = Set<String>()
        var pendingIDs = Set<String>()
    }

    private func process(scope: String, session: VaultSession, retry token: String?) throws {
        let binding = try binding(scope: scope)
        guard let header = try storage.vaultHeader(), header.isAuthentic(dek: session.dek),
              binding.matches(header) else { throw VaultUnlockError.headerConflict }
        let context = try storage.context()
        let descriptor: FetchDescriptor<StoredCloudPacket>
        if let token {
            descriptor = FetchDescriptor(predicate: #Predicate { $0.scope == scope && $0.token == token })
        } else {
            descriptor = FetchDescriptor(predicate: #Predicate { $0.scope == scope && $0.reviewReason == nil },
                                         sortBy: [SortDescriptor(\.sequence)])
        }
        let packets = try context.fetch(descriptor).filter(\.isAccountChange)
        guard !packets.isEmpty else { return }
        let crypto = CryptoService(key: session.dek, legacyKey: header.unwrapLegacyKey(dek: session.dek))
        defer { crypto.wipe() }
        var changes = Changes()
        var disputed = Set(try heldPackets(scope: scope).map(\.recordID))
        for packet in packets {
            if token == nil && disputed.contains(packet.recordName) {
                packet.reviewReason = packet.archive == nil ? Review.disputedDeletion.rawValue : Review.pendingEdit.rawValue
                continue
            }
            do {
                try apply(packet, in: context, crypto: crypto, changes: &changes)
                context.delete(packet)
                if try storage.fetchAccount(packet.recordName, in: context)?.needsSync == true {
                    changes.pendingIDs.insert(packet.recordName)
                }
            } catch let reason as Review {
                packet.reviewReason = reason.rawValue
            } catch let reason as AccountCloudRecord.InvalidRecord {
                packet.reviewReason = reason.rawValue
            }
            if packet.reviewReason != nil { disputed.insert(packet.recordName) }
        }
        if !changes.changedIDs.isEmpty {
            try storage.saveChanges(in: context, pendingIDs: Array(changes.pendingIDs), changedIDs: Array(changes.changedIDs))
        } else {
            try context.save()
            storage.notifyPending(Array(changes.pendingIDs))
        }
        version &+= 1
    }

    private enum Review: String, Error {
        case wrongTypeOrZone, damagedArchive, unreadableCiphertext, pendingEdit, conflictingClock, disputedDeletion
    }

    private func apply(_ packet: StoredCloudPacket, in context: ModelContext, crypto: CryptoService, changes: inout Changes) throws {
        guard packet.isAccountChange, !packet.recordName.isEmpty else { throw Review.wrongTypeOrZone }
        let existing = try storage.fetchAccount(packet.recordName, in: context)
        guard let bytes = packet.archive else {
            // Physical deletion has no authenticated clock or tombstone. Preserve a surviving local
            // account, including an unsent edit, until the conflict can be reviewed.
            guard let existing else { return }
            existing.systemFields = nil
            if existing.needsSync { changes.pendingIDs.insert(existing.id) }
            if !existing.tombstone { throw Review.disputedDeletion }
            return
        }
        guard let wire = try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKRecord.self, from: bytes),
              wire.recordID.recordName == packet.recordName else { throw Review.damagedArchive }
        var remote = try AccountCloudRecord.decode(wire)
        if remote.isDeleted {
            remote.accountData = Data()
            remote.iv = Data()
            if let existing, !existing.tombstone, existing.needsSync || remote.modifiedAt <= existing.modifiedAt {
                existing.systemFields = remote.systemFields
                if existing.needsSync { changes.pendingIDs.insert(existing.id) }
                throw Review.disputedDeletion
            }
            if let existing, existing.needsSync {
                existing.systemFields = remote.systemFields
                changes.pendingIDs.insert(existing.id)
                return
            }
            store(remote, replacing: existing, in: context, changes: &changes)
            return
        }
        guard let decoded = AccountData(record: remote, cm: crypto), decoded.id == remote.id else { throw Review.unreadableCiphertext }
        guard let existing else {
            store(remote, replacing: nil, in: context, changes: &changes)
            return
        }
        // An offline edit based on this exact server change tag has no competing edit.
        if existing.needsSync, let tag = wire.recordChangeTag,
           AccountCloudRecord.makeRecord(existing.record).recordChangeTag == tag { return }
        existing.systemFields = remote.systemFields
        if existing.needsSync { changes.pendingIDs.insert(existing.id) }
        guard !existing.tombstone else { throw Review.disputedDeletion }
        guard let local = AccountData(record: existing.record, cm: crypto) else { throw Review.unreadableCiphertext }
        let result = CloudAccountMerge.resolve(local: local, remote: decoded, pending: existing.needsSync,
                                              localModified: existing.modifiedAt, remoteModified: remote.modifiedAt)
        if result.account == decoded, !existing.needsSync, !result.needsReview {
            if !LegacyVaultSnapshot.matches(existing.record, remote) { store(remote, replacing: existing, in: context, changes: &changes) }
        } else if result.account != local {
            let update = try VaultService.reencrypted(result.account, crypto: crypto)
            existing.iv = update.iv
            existing.accountData = update.accountData
            existing.cipherVersion = update.cipherVersion
            existing.modifiedAt = max(existing.modifiedAt, remote.modifiedAt)
            try existing.markForUpload()
            changes.pendingIDs.insert(existing.id)
            changes.changedIDs.insert(existing.id)
        } else if result.account != decoded, !existing.needsSync, !result.needsReview {
            // The decrypted local modification is newer than the server's.
            try existing.markForUpload()
            changes.pendingIDs.insert(existing.id)
        }
        if result.needsReview { throw existing.needsSync ? Review.pendingEdit : Review.conflictingClock }
    }

    private func store(_ row: AccountRecord, replacing existing: StoredAccount?, in context: ModelContext, changes: inout Changes) {
        if let existing { existing.fill(row) }
        else { context.insert(StoredAccount(row)) }
        changes.changedIDs.insert(row.id)
    }
}
