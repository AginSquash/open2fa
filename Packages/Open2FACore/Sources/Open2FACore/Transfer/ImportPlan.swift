import Foundation

/// Deterministic decisions for one file. Divergent copies of one ID in the file
/// have no unambiguous winner. Changes to existing IDs require explicit approval.
public struct ImportPlan: Sendable {
    public private(set) var added: [AccountData] = []
    public private(set) var updates: [AccountData] = []
    public private(set) var blocked: [AccountData] = []
    public private(set) var skipped = 0
    public private(set) var previousCounters: [String: UInt] = [:]

    private let incoming: [AccountData]
    private let existing: [AccountData]
    private let deletedIDs: Set<String>
    public let confirmed: Set<String>
    public var accepted: [AccountData] { updates.filter { confirmed.contains($0.id) } }
    public var omitted: Int { skipped + blocked.count + updates.count - accepted.count }

    public func resolving(_ selection: Set<String>) -> Self {
        guard selection != confirmed else { return self }
        return Self(incoming: incoming, existing: existing, deletedIDs: deletedIDs, confirmed: selection)
    }

    public init(incoming: [AccountData], existing: [AccountData], deletedIDs: Set<String> = [],
                confirmed: Set<String> = []) {
        self.incoming = incoming
        self.existing = existing
        self.deletedIDs = deletedIDs
        self.confirmed = confirmed
        var final = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        let groups = Dictionary(grouping: incoming, by: \.id)
        var processed = Set<String>()
        var updateIndex = [String: Int]()
        var newRows: [AccountData] = []

        // Only approved stable-ID changes affect the identities available for matching aliases.
        for item in incoming where processed.insert(item.id).inserted {
            let group = groups[item.id] ?? [item]
            guard group.dropFirst().allSatisfy({ Self.sameContents($0, item) }), !deletedIDs.contains(item.id) else {
                blocked += group
                continue
            }
            skipped += group.count - 1
            guard let stored = final[item.id] else { newRows.append(item); continue }
            var proposed = item
            if Self.sameCounter(stored, item) { proposed.counter = max(stored.counter, item.counter) }
            guard !Self.sameContents(stored, proposed) else { skipped += 1; continue }
            updateIndex[item.id] = updates.count
            updates.append(proposed)
            if confirmed.contains(item.id) { final[item.id] = proposed }
        }

        var identities = [Identity: AccountData]()
        for row in existing {
            guard let value = final[row.id] else { continue }
            let key = Identity(value)
            if let other = identities[key], other.id < value.id { continue }
            identities[key] = value
        }
        var addIndex = [String: Int]()
        for item in newRows {
            let key = Identity(item)
            guard let duplicate = identities[key] else {
                identities[key] = item
                addIndex[item.id] = added.count
                added.append(item)
                continue
            }
            skipped += 1
            guard item.type == .HOTP, item.counter > duplicate.counter else { continue }
            if let index = addIndex[duplicate.id] {
                added[index].counter = max(added[index].counter, item.counter)
            } else if let index = updateIndex[duplicate.id] {
                guard Self.sameCounter(updates[index], item) else { continue }
                updates[index].counter = max(updates[index].counter, item.counter)
            } else {
                var advance = duplicate
                advance.counter = item.counter
                updateIndex[duplicate.id] = updates.count
                updates.append(advance)
                skipped -= 1
            }
        }
        for row in existing {
            guard let index = updateIndex[row.id], Self.sameCounter(row, updates[index]),
                  row.counter != updates[index].counter else { continue }
            previousCounters[row.id] = row.counter
        }
    }

    private static func sameCounter(_ lhs: AccountData, _ rhs: AccountData) -> Bool {
        lhs.type == .HOTP && rhs.type == .HOTP && lhs.secret == rhs.secret &&
        lhs.digits == rhs.digits && lhs.algorithm == rhs.algorithm && lhs.steam == rhs.steam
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
