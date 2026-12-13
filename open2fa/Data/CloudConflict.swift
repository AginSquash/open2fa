import CloudKit
import Foundation
import SwiftData

/// Values retained by the comparison screen contain labels and encrypted revisions only.
struct CloudConflict: Identifiable {
    enum Choice { case local, remote, retry }
    let id: String
    let scope: String
    let localLabel: String?
    let remoteLabel: String?
    let differentSecrets: Bool
    let canChoose: Bool
    fileprivate let local: AccountRecord?
    fileprivate let tokens: [String]
    var involvesDeletion: Bool { localLabel == nil || remoteLabel == nil }
}

extension CloudInbox {
    private func wire(_ packet: StoredCloudPacket) throws -> CKRecord? {
        guard packet.recordType == AccountCloudRecord.recordType,
              packet.zoneName == AccountCloudRecord.zoneID.zoneName,
              packet.zoneOwner == AccountCloudRecord.zoneID.ownerName else { throw VaultUnlockError.needsRecovery }
        guard let data = packet.archive else { return nil }
        guard let record = try NSKeyedUnarchiver.unarchivedObject(ofClass: CKRecord.self, from: data),
              record.recordID == AccountCloudRecord.recordID(packet.recordName) else { throw VaultUnlockError.needsRecovery }
        return record
    }

    private func plaintext(_ row: AccountRecord?, crypto: CryptoService) throws -> AccountData? {
        guard let row, !row.isDeleted else { return nil }
        guard let decoded = AccountData(record: row, cm: crypto), decoded.id == row.id else {
            throw VaultUnlockError.needsRecovery
        }
        try decoded.validateOTP()
        return decoded
    }

    func comparisons(scope: String, session: VaultSession) throws -> [CloudConflict] {
        let binding = try binding(scope: scope)
        guard binding.matches(session.header), session.header.isAuthentic(dek: session.dek) else {
            throw VaultUnlockError.headerConflict
        }
        let context = try storage.context()
        let rows = try context.fetch(FetchDescriptor<StoredCloudPacket>(predicate: #Predicate { $0.scope == scope },
                                                                       sortBy: [SortDescriptor(\.sequence)]))
        let crypto = CryptoService(key: session.dek, legacyKey: session.legacyKey)
        defer { crypto.wipe() }
        func label(_ value: AccountData) -> String {
            value.issuer.isEmpty ? value.name : value.issuer + " · " + value.name
        }
        let groups = Dictionary(grouping: rows, by: \.recordName)
        return try groups.keys.sorted().compactMap { id in
            guard let packets = groups[id], let latest = packets.last,
                  packets.contains(where: { $0.reviewReason != nil }) else { return nil }
            let local = try storage.fetchAccount(id, in: context)?.record
            var lhs: AccountData?
            var rhs: AccountData?
            var readable = false
            do {
                lhs = try plaintext(local, crypto: crypto)
                rhs = try plaintext(wire(latest).map(AccountCloudRecord.decode), crypto: crypto)
                readable = local != nil && packets.allSatisfy { $0.reviewReason != nil }
            } catch { readable = false }
            return CloudConflict(id: id, scope: scope, localLabel: lhs.map(label), remoteLabel: rhs.map(label),
                                 differentSecrets: lhs != nil && rhs != nil && lhs?.secret != rhs?.secret,
                                 canChoose: readable, local: local, tokens: packets.map(\.token))
        }
    }

    /// The remote read never holds an open write context or a plaintext account across suspension.
    func resolve(_ item: CloudConflict, choice: CloudConflict.Choice, repository: AccountRepository,
                 connection: CloudConnection, cloud: any CloudGateway) async throws {
        let expected = try binding(scope: item.scope)
        let epoch = repository.generation
        try repository.check(epoch)
        guard try await connection.verifiedBinding() == expected else { throw VaultUnlockError.headerConflict }
        let current = try await cloud.currentRecord(id: item.id)
        guard try await connection.verifiedBinding() == expected else { throw VaultUnlockError.headerConflict }
        try repository.check(epoch)
        let session = try repository.currentSession()
        let context = try storage.context()
        let scope = item.scope
        let id = item.id
        let descriptor = FetchDescriptor<StoredCloudPacket>(
            predicate: #Predicate { $0.scope == scope && $0.recordName == id },
            sortBy: [SortDescriptor(\.sequence)])
        let packets = try context.fetch(descriptor)
        let stored = try storage.fetchAccount(id, in: context)
        guard let latest = packets.last, packets.map(\.token) == item.tokens, stored?.record == item.local else {
            throw AccountEditorError.changed
        }
        let remote = try current.map(AccountCloudRecord.decode)
        let seen = try? wire(latest)
        let sameVersion: Bool
        if let seen, let prior = try? AccountCloudRecord.decode(seen), let remote {
            sameVersion = seen.recordChangeTag == current?.recordChangeTag &&
                prior.modifiedAt == remote.modifiedAt && LegacyVaultSnapshot.matches(prior, remote)
        } else {
            sameVersion = latest.archive == nil && current == nil
        }
        guard sameVersion else {
            let removed = [(id: AccountCloudRecord.recordID(id), type: AccountCloudRecord.recordType)]
            try receive(modifications: current.map { [$0] } ?? [], deletions: current == nil ? removed : [],
                        scope: scope, session: session)
            throw AccountEditorError.changed
        }
        if choice == .retry {
            try retry(packet: latest.token, scope: scope, session: session)
            return
        }
        guard item.canChoose, let stored else { throw VaultUnlockError.needsRecovery }
        let crypto = CryptoService(key: session.dek, legacyKey: session.legacyKey)
        defer { crypto.wipe() }
        let lhs = try plaintext(stored.record, crypto: crypto)
        let rhs = try plaintext(remote, crypto: crypto)
        var selected = choice == .local ? lhs : rhs
        // Every readable packet contributes its counter only to the same secret.
        if var hotp = selected, hotp.type == .HOTP {
            let versions = packets.compactMap { packet -> AccountData? in
                try? plaintext(wire(packet).map(AccountCloudRecord.decode), crypto: crypto)
            }
            for account in versions + [lhs, rhs].compactMap({ $0 }) where account.type == .HOTP && account.secret == hotp.secret {
                hotp.counter = max(hotp.counter, account.counter)
            }
            selected = hotp
        }
        let upload = choice == .local || selected != rhs
        let date = max(Date(), max(stored.modifiedAt, remote?.modifiedAt ?? .distantPast).addingTimeInterval(1))
        if upload, var account = selected {
            account.modified_date = max(date, max(lhs?.modified_date ?? .distantPast, rhs?.modified_date ?? .distantPast).addingTimeInterval(1))
            let encrypted = try VaultService.reencrypted(account, crypto: crypto)
            stored.fill(AccountRecord(id: id, iv: encrypted.iv, accountData: encrypted.accountData,
                                      cipherVersion: encrypted.cipherVersion, isDeleted: false,
                                      modifiedAt: account.modified_date, systemFields: remote?.systemFields))
        } else if let remote, !upload && !remote.isDeleted {
            stored.fill(remote)
        } else {
            stored.fill(AccountRecord(id: id, iv: Data(), accountData: Data(), cipherVersion: stored.cipherVersion,
                                      isDeleted: true, modifiedAt: upload ? date : remote?.modifiedAt ?? date,
                                      systemFields: remote?.systemFields))
        }
        if upload { try stored.markForUpload() }
        for packet in packets { context.delete(packet) }
        try storage.checkCloudBatchWrite()
        try storage.saveChanges(in: context, pendingIDs: upload ? [id] : [], changedIDs: [id])
        didResolve()
    }
}
