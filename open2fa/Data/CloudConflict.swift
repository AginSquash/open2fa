import CloudKit
import Foundation
import SwiftData

/// Values retained by the comparison screen contain labels and encrypted revisions only.
struct CloudConflict: Identifiable {
    enum Choice { case local, remote, retry, repairFromDevice, repairFromCloud }
    enum Issue: CaseIterable { case deviceCopy, cloudCopy, bothCopies, malformed, noDeviceCopy, pending }
    let id: String
    let scope: String
    let reference: Int64
    let localLabel: String?
    let remoteLabel: String?
    let remoteDate: Date?
    let remoteDeleted: Bool
    let previousLabel: String?
    let isPostponed: Bool
    var hasLocalCopy: Bool { local != nil }
    var localDate: Date? { local?.modifiedAt == .distantPast ? nil : local?.modifiedAt }
    var localDeleted: Bool { local?.isDeleted == true }
    var versionCount: Int { tokens.count }
    let differentSecrets: Bool
    let issue: Issue?
    var canChoose: Bool { issue == nil }
    fileprivate let local: AccountRecord?
    fileprivate let tokens: [String]
    var involvesDeletion: Bool { localLabel == nil || remoteLabel == nil }
    var repair: Choice? {
        switch issue {
        case .cloudCopy where localLabel != nil: .repairFromDevice
        case .deviceCopy, .noDeviceCopy: remoteLabel == nil ? nil : .repairFromCloud
        default: nil
        }
    }
}

extension CloudInbox {
    private func wire(_ packet: StoredCloudPacket) throws -> CKRecord? {
        guard packet.isAccountChange else { throw VaultUnlockError.needsRecovery }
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
        let groups = Dictionary(grouping: rows.filter(\.isAccountChange), by: \.recordName)
        return try groups.keys.sorted().compactMap { id in
            guard let packets = groups[id], let first = packets.first, let latest = packets.last,
                  packets.contains(where: { $0.reviewReason != nil }) else { return nil }
            let local = try storage.fetchAccount(id, in: context)?.record
            // A failed check on one side must not hide a verified name on the other.
            // A verified deletion is a successful read with a nil value.
            let device = Result { try plaintext(local, crypto: crypto) }
            let archived = Result { try wire(latest) }
            let record = Result { try archived.get().map(AccountCloudRecord.decode) }
            let cloud = Result { try plaintext(record.get(), crypto: crypto) }
            let issue: CloudConflict.Issue?
            if packets.contains(where: { $0.reviewReason == nil }) {
                issue = .pending
            } else if case .failure = record {
                issue = .malformed
            } else {
                switch (device, cloud) {
                case (.failure, .failure): issue = .bothCopies
                case (.failure, _): issue = .deviceCopy
                case (_, .failure): issue = .cloudCopy
                case (.success, .success): issue = local == nil ? .noDeviceCopy : nil
                }
            }
            let lhs = try? device.get()
            let rhs = try? cloud.get()
            var previousLabel: String?
            if issue != nil, lhs == nil, rhs == nil {
                for earlier in packets.dropLast().reversed() {
                    if let verified = try? plaintext(wire(earlier).map(AccountCloudRecord.decode), crypto: crypto) {
                        previousLabel = label(verified)
                        break
                    }
                }
            }
            let remote = try? record.get()
            let serverDate = try? archived.get()?.modificationDate
            let date = serverDate ?? remote?.modifiedAt
            return CloudConflict(id: id, scope: scope, reference: first.sequence,
                                 localLabel: lhs.map(label), remoteLabel: rhs.map(label),
                                 remoteDate: date == .distantPast ? nil : date,
                                 remoteDeleted: remote?.isDeleted == true || latest.archive == nil,
                                 previousLabel: previousLabel, isPostponed: packets.allSatisfy(\.isPostponed),
                                 differentSecrets: lhs != nil && rhs != nil && lhs?.secret != rhs?.secret,
                                 issue: issue, local: local, tokens: packets.map(\.token))
        }
    }

    private func checkedPackets(_ item: CloudConflict, in context: ModelContext) throws -> [StoredCloudPacket] {
        let scope = item.scope
        let id = item.id
        let descriptor = FetchDescriptor<StoredCloudPacket>(
            predicate: #Predicate { $0.scope == scope && $0.recordName == id },
            sortBy: [SortDescriptor(\.sequence)])
        let packets = try context.fetch(descriptor).filter(\.isAccountChange)
        guard packets.map(\.token) == item.tokens, packets.allSatisfy(\.isPostponed) == item.isPostponed,
              try storage.fetchAccount(id, in: context)?.record == item.local else { throw AccountEditorError.changed }
        return packets
    }

    /// Local only. A newly received revision has its own token and reopens the review.
    func setPostponed(_ postponed: Bool, item: CloudConflict, session: VaultSession) throws {
        let binding = try binding(scope: item.scope)
        guard binding.matches(session.header), session.header.isAuthentic(dek: session.dek),
              item.issue != .pending else { throw AccountEditorError.changed }
        let context = try storage.context()
        for packet in try checkedPackets(item, in: context) { packet.isPostponed = postponed }
        try context.save()
        didResolve()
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
        let packets = try checkedPackets(item, in: context)
        let stored = try storage.fetchAccount(id, in: context)
        guard let latest = packets.last else { throw AccountEditorError.changed }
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
            if choice == .retry { return }
            throw AccountEditorError.changed
        }
        if choice == .retry {
            // Re-read both copies in comparisons(). Replaying just the newest
            // packet could apply it without confirmation and expose a stale one.
            if item.issue == .pending { try drain(scope: scope, session: session) }
            return
        }
        let repairing = choice == .repairFromDevice || choice == .repairFromCloud
        guard repairing ? item.repair == choice : item.canChoose else { throw VaultUnlockError.needsRecovery }
        let crypto = CryptoService(key: session.dek, legacyKey: session.legacyKey)
        defer { crypto.wipe() }
        // A repair may replace an unreadable copy, but its source must be a live
        // account that passes fresh decryption, identity and OTP validation.
        let lhs = choice == .repairFromCloud ? nil : try plaintext(stored?.record, crypto: crypto)
        let rhs = choice == .repairFromDevice ? nil : try plaintext(remote, crypto: crypto)
        let useLocal = choice == .local || choice == .repairFromDevice
        var selected = useLocal ? lhs : rhs
        guard !repairing || selected != nil else { throw VaultUnlockError.needsRecovery }
        let destination: StoredAccount
        if let stored {
            destination = stored
        } else if choice == .repairFromCloud, let remote {
            destination = StoredAccount(remote)
            context.insert(destination)
        } else { throw AccountEditorError.changed }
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
        let upload = useLocal || selected != rhs
        let date = max(Date(), max(destination.modifiedAt, remote?.modifiedAt ?? .distantPast).addingTimeInterval(1))
        if upload, var account = selected {
            account.modified_date = max(date, max(lhs?.modified_date ?? .distantPast, rhs?.modified_date ?? .distantPast).addingTimeInterval(1))
            let encrypted = try VaultService.reencrypted(account, crypto: crypto)
            destination.fill(AccountRecord(id: id, iv: encrypted.iv, accountData: encrypted.accountData,
                                      cipherVersion: encrypted.cipherVersion, isDeleted: false,
                                      modifiedAt: account.modified_date, systemFields: remote?.systemFields))
        } else if let remote, !upload && !remote.isDeleted {
            destination.fill(remote)
        } else {
            destination.fill(AccountRecord(id: id, iv: Data(), accountData: Data(), cipherVersion: destination.cipherVersion,
                                      isDeleted: true, modifiedAt: upload ? date : remote?.modifiedAt ?? date,
                                      systemFields: remote?.systemFields))
        }
        if upload { try destination.markForUpload() }
        for packet in packets { context.delete(packet) }
        try storage.checkCloudBatchWrite()
        try storage.saveChanges(in: context, pendingIDs: upload ? [id] : [], changedIDs: [id])
        didResolve()
    }
}
