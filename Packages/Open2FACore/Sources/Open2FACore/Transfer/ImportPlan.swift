import Foundation

/// Deterministic decisions for one file. Divergent copies of one ID in the file
/// have no unambiguous winner. Changes to existing IDs require explicit approval.
public struct ImportPlan: Sendable {
    public private(set) var added: [AccountData] = []
    public private(set) var updates: [AccountData] = []
    public private(set) var blocked: [AccountData] = []
    public private(set) var skipped = 0

    public init(incoming: [AccountData], existing: [AccountData], deletedIDs: Set<String> = []) {
        let local = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        let groups = Dictionary(grouping: incoming, by: \.id)
        var processed = Set<String>()
        var semantic = Dictionary(existing.map { (Identity($0), $0) }, uniquingKeysWith: { first, _ in first })
        // Stable-ID decisions precede any semantic duplicate of the same account.
        let ordered = incoming.filter { local[$0.id] != nil } + incoming.filter { local[$0.id] == nil }
        for item in ordered where processed.insert(item.id).inserted {
            let group = groups[item.id] ?? [item]
            guard group.dropFirst().allSatisfy({ Self.sameContents($0, item) }), !deletedIDs.contains(item.id) else {
                blocked += group
                continue
            }
            skipped += group.count - 1
            if let stored = local[item.id] {
                var proposed = item
                if stored.type == .HOTP, item.type == .HOTP, stored.secret == item.secret {
                    proposed.counter = max(stored.counter, item.counter)
                }
                if Self.sameContents(stored, proposed) { skipped += 1 }
                else {
                    updates.append(proposed)
                    semantic[Identity(proposed)] = proposed
                }
            } else if let duplicate = semantic[Identity(item)] {
                skipped += 1
                if item.type == .HOTP, item.counter > duplicate.counter {
                    if let index = added.firstIndex(where: { $0.id == duplicate.id }) {
                        added[index].counter = max(added[index].counter, item.counter)
                    } else if let index = updates.firstIndex(where: { $0.id == duplicate.id }) {
                        updates[index].counter = max(updates[index].counter, item.counter)
                    } else if local[duplicate.id] != nil {
                        var update = duplicate
                        update.counter = item.counter
                        updates.append(update)
                        skipped -= 1
                    }
                }
            } else {
                semantic[Identity(item)] = item
                added.append(item)
            }
        }
    }

    private static func sameContents(_ lhs: AccountData, _ rhs: AccountData) -> Bool {
        var copy = rhs
        copy.modified_date = lhs.modified_date
        return lhs == copy
    }

    private struct Identity: Hashable {
        let name: String
        let issuer: String
        let secret: Data
        let hotp: Bool
        let steam: Bool
        let algorithm: OTPHashAlgorithm
        let digits: Int
        let period: Int

        init(_ value: AccountData) {
            name = value.name
            issuer = value.issuer
            secret = value.secret
            hotp = value.type == .HOTP
            steam = value.steam
            algorithm = value.algorithm
            digits = value.digits
            period = value.period
        }
    }
}
