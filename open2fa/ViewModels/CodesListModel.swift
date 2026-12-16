import Foundation

@MainActor
@Observable
final class CodesListModel {
    private(set) var codes: [AccountCurrentCode] = []
    private(set) var undecryptableCount = 0
    private(set) var isActive = false
    private(set) var hasLoadedSnapshot = false
    var query = ""
    var selectedTag: String? = nil
    var showFavoritesOnly: Bool = false

    private var sources: [String: AccountRecord] = [:]
    private var accounts: [AccountData] = []
    private let clock: any AppClock

    private struct OTPParameters: Equatable {
        enum Generator: Equatable {
            case totp(period: Int, digits: Int, algorithm: OTPHashAlgorithm)
            case hotp(counter: UInt, digits: Int, algorithm: OTPHashAlgorithm)
            case steam
        }

        let secret: Data
        let generator: Generator

        init(_ account: AccountData) {
            secret = account.secret
            if account.steam {
                generator = .steam
            } else if account.type == .HOTP {
                generator = .hotp(counter: account.counter, digits: account.digits, algorithm: account.algorithm)
            } else {
                generator = .totp(period: account.period, digits: account.digits, algorithm: account.algorithm)
            }
        }
    }

    private struct Entry {
        let parameters: OTPParameters
        var step: Double
        var current: String?
        var next: String?
        var hasNext: Bool
    }

    private var cache = [String: Entry]()
    private var indices = [String: Int]()
    private var lastTime: TimeInterval?
    private var nextUpdate = -Double.infinity
    private let generate: (AccountData, Date) -> String?

    init(clock: any AppClock, generate: @escaping (AccountData, Date) -> String? = { $0.code(at: $1) }) {
        self.clock = clock
        self.generate = generate
    }

    func apply(_ repository: AccountRepository) {
        apply(repository.lastAccounts, failed: repository.undecryptableCount, sources: repository.cachedRows)
    }

    func apply(_ accounts: [AccountData], failed: Int, sources: [String: AccountRecord] = [:]) {
        self.sources = sources
        self.accounts = accounts
        indices = Dictionary(uniqueKeysWithValues: accounts.enumerated().map { ($0.element.id, $0.offset) })
        cache = cache.filter { indices[$0.key] != nil }
        undecryptableCount = failed
        nextUpdate = -.infinity
        rebuild()
        if accounts.isEmpty && failed == 0 { resetFilters() }
        if let selectedTag {
            self.selectedTag = availableTags.first { Self.matches(selectedTag, $0.tag) }?.tag
        }
        hasLoadedSnapshot = true
    }

    func rebuild() {
        let now = clock.now()
        let time = now.timeIntervalSince1970
        guard lastTime == nil || time < (lastTime ?? time) || time >= nextUpdate else { return }
        lastTime = time
        nextUpdate = .infinity
        codes = accounts.map { account in
            let parameters = OTPParameters(account)
            let period = Double(max(account.effectivePeriod, 1))
            let timed = account.steam || account.type == .TOTP
            let step = timed ? floor(time / period) : 0
            let end = (step + 1) * period
            let preview = timed && end - time < 5
            if timed {
                nextUpdate = min(nextUpdate, preview ? end : (end - 5).nextUp)
            }
            var entry: Entry
            if let cached = cache[account.id], cached.parameters == parameters, cached.step == step {
                entry = cached
            } else {
                let current: String?
                if let cached = cache[account.id], cached.parameters == parameters, cached.hasNext, cached.step + 1 == step {
                    current = cached.next
                } else {
                    current = generate(account, now)
                }
                entry = Entry(parameters: parameters, step: step, current: current, next: nil, hasNext: false)
            }
            if preview, !entry.hasNext {
                entry.next = generate(account, Date(timeIntervalSince1970: end))
                entry.hasNext = true
            }
            cache[account.id] = entry
            var code = AccountCurrentCode(account, currentCode: entry.current, now: now, upcomingCode: preview ? entry.next : nil)
            code.source = sources[account.id]
            return code
        }
    }

    enum ListState: Equatable { case empty, unreadable, filtered, populated }
    enum Countdown: Equatable { case none, shared(Int), individual }

    struct Presentation {
        let rows: [AccountCurrentCode]
        let state: ListState
        let countdown: Countdown
    }

    var presentation: Presentation {
        let rows = visible()
        let state: ListState
        if codes.isEmpty {
            state = undecryptableCount == 0 ? .empty : .unreadable
        } else {
            state = rows.isEmpty ? .filtered : .populated
        }

        // AccountCurrentCode already holds the effective period, including Steam's 30 seconds.
        var countdown = Countdown.none
        for row in rows where row.steam || row.type == .TOTP {
            if case .shared(let period) = countdown, period != row.period {
                countdown = .individual
                break
            }
            countdown = .shared(row.period)
        }
        return Presentation(rows: rows, state: state, countdown: countdown)
    }

    var hasFilters: Bool {
        showFavoritesOnly || selectedTag != nil || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func resetFilters() {
        query = ""
        selectedTag = nil
        showFavoritesOnly = false
    }

    private static func tagKey(_ tag: String) -> String {
        tag.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: .caseInsensitive, locale: .current)
    }

    static func uniqueTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert(tagKey($0)).inserted }
    }

    static func matches(_ selection: String?, _ tag: String) -> Bool {
        selection.map { tagKey($0) == tagKey(tag) } ?? false
    }

    var availableTags: [(tag: String, count: Int)] {
        var counts: [String: (tag: String, count: Int)] = [:]
        for code in codes {
            var seen = Set<String>()
            for tag in code.tags {
                let key = Self.tagKey(tag)
                guard !key.isEmpty, seen.insert(key).inserted else { continue }
                counts[key, default: (tag.trimmingCharacters(in: .whitespacesAndNewlines), 0)].count += 1
            }
        }
        return counts.values.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.tag.localizedCaseInsensitiveCompare(rhs.tag) == .orderedAscending
        }
    }

    var favoritesCount: Int {
        codes.count { $0.isFavorite }
    }

    func visible() -> [AccountCurrentCode] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let tag = selectedTag?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasTag = tag.map { !$0.isEmpty } ?? false
        guard showFavoritesOnly || hasTag || !text.isEmpty else { return codes }
        return codes.filter { code in
            if showFavoritesOnly && !code.isFavorite { return false }
            if let tag, hasTag {
                guard code.tags.contains(where: { Self.matches(tag, $0) }) else { return false }
            }
            if !text.isEmpty {
                let matchesQuery = code.name.localizedStandardContains(text)
                    || code.issuer.localizedStandardContains(text)
                    || code.tags.contains { $0.localizedStandardContains(text) }
                if !matchesQuery { return false }
            }
            return true
        }
    }

    func accountData(id: String) -> AccountData? {
        indices[id].map { accounts[$0] }
    }

    var accountData: [AccountData] { accounts }

    func setActive(_ active: Bool) {
        isActive = active
        if active { rebuild() }
    }

    func wipe() {
        hasLoadedSnapshot = false
        sources.removeAll()
        accounts = []
        indices.removeAll()
        cache.removeAll()
        lastTime = nil
        nextUpdate = -.infinity
        codes = []
        undecryptableCount = 0
        isActive = false
        resetFilters()
    }
}
