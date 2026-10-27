import Foundation

@MainActor
@Observable
final class CodesListModel {
    private(set) var codes: [AccountCurrentCode] = []
    private(set) var undecryptableCount = 0
    private(set) var isActive = false
    var query = ""

    private var accounts: [AccountData] = []
    private let clock: any AppClock

    init(clock: any AppClock) {
        self.clock = clock
    }

    func apply(_ accounts: [AccountData], failed: Int) {
        self.accounts = accounts
        undecryptableCount = failed
        rebuild()
    }

    func rebuild() {
        let now = clock.now()
        codes = accounts.map { AccountCurrentCode($0, currentCode: $0.code(at: now), now: now) }
    }

    func visible() -> [AccountCurrentCode] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return codes }
        return codes.filter {
            $0.name.localizedStandardContains(text)
                || $0.issuer.localizedStandardContains(text)
                || $0.tags.contains { $0.localizedStandardContains(text) }
        }
    }

    func accountData(id: String) -> AccountData? {
        accounts.first { $0.id == id }
    }

    var accountData: [AccountData] { accounts }

    func setActive(_ active: Bool) {
        isActive = active
        if active { rebuild() }
    }

    func wipe() {
        accounts = []
        codes = []
        undecryptableCount = 0
        isActive = false
    }
}
