import XCTest
@testable import open2fa

@MainActor
final class CodesListModelTests: XCTestCase {
    func testDeletingLastAccountClearsSearchAndPinnedFilterBeforeAddingAnother() {
        let model = CodesListModel(clock: ManualClock(.now))
        model.apply([Sample.totp(name: "old")], failed: 0)
        model.query = "old"
        model.showFavoritesOnly = true
        model.apply([], failed: 0)
        XCTAssertFalse(model.hasFilters)
        model.apply([Sample.totp(name: "new")], failed: 0)
        XCTAssertEqual(model.presentation.rows.map(\.name), ["new"])
    }

    func testEditorAndDetailsUseSameTagIdentityAsFilters() {
        XCTAssertEqual(CodesListModel.uniqueTags([" Work ", "work", "HOME", "", "  ", "home"]), ["Work", "HOME"])
    }

    func testListStatesAndTagCountsShareOneFilterRule() {
        let model = CodesListModel(clock: ManualClock(.now))
        XCTAssertEqual(model.presentation.state, .empty)
        model.apply([], failed: 2)
        XCTAssertEqual(model.presentation.state, .unreadable)
        var a = Sample.totp(name: "a")
        var b = Sample.totp(name: "b")
        a.tags = [" Work ", "work"]
        b.tags = ["WORK"]
        model.apply([a, b], failed: 1)
        XCTAssertEqual(model.availableTags.count, 1)
        XCTAssertEqual(model.availableTags.first?.count, 2)
        model.selectedTag = "WoRk"
        XCTAssertEqual(model.presentation.rows.count, 2)
        XCTAssertEqual(model.undecryptableCount, 1)
        model.query = "missing"
        model.showFavoritesOnly = true
        XCTAssertEqual(model.presentation.state, .filtered)
        model.resetFilters()
        XCTAssertFalse(model.hasFilters)
        XCTAssertEqual(model.presentation.state, .populated)
        XCTAssertEqual(model.presentation.rows.count, 2)
    }

    func testCountdownUsesOnlyVisibleTimedRowsAndEffectivePeriods() throws {
        let clock = ManualClock(Date(timeIntervalSince1970: 29))
        let model = CodesListModel(clock: clock)
        var slow = Sample.totp(name: "slow")
        slow.period = 60
        var steam = Sample.steam()
        steam.period = 60
        model.apply([slow, Sample.hotp()], failed: 0)
        guard case .shared(let period) = model.presentation.countdown else { return XCTFail() }
        XCTAssertEqual(period, 60)
        XCTAssertEqual(CycleClockState.evaluate(at: clock.now(), period: period).remainingSeconds, 31)
        clock.advance(31)
        model.rebuild()
        XCTAssertEqual(CycleClockState.evaluate(at: clock.now(), period: period).remainingSeconds, 60)
        model.apply([slow, steam, Sample.hotp()], failed: 0)
        XCTAssertEqual(model.presentation.countdown, .individual)
        model.query = "steam"
        XCTAssertEqual(model.presentation.countdown, .shared(30))
        model.query = "hotp"
        XCTAssertEqual(model.presentation.countdown, .none)
        model.query = "slow"
        XCTAssertEqual(model.presentation.countdown, .shared(60))
        model.query = "missing"
        XCTAssertEqual(model.presentation.countdown, .none)
    }

    func testHashCountAtPreviewBoundaryClockChangesAndReset() {
        for size in [10, 100, 1_000] {
            let clock = ManualClock(Date(timeIntervalSince1970: 40))
            var calls = 0
            let model = CodesListModel(clock: clock) { account, date in
                calls += 1
                return account.code(at: date)
            }
            let accounts = (0..<size).map { Sample.totp(name: String($0)) }
            let baselineStart = ContinuousClock.now
            var baselineCount = 0
            for tick in 1...40 {
                let at = clock.now().addingTimeInterval(Double(tick) * 0.25)
                for account in accounts {
                    if account.code(at: at) != nil { baselineCount += 1 }
                    if account.upcomingCode(at: at) != nil { baselineCount += 1 }
                }
            }
            print("OTP reference: \(size) accounts, 40 mid-step ticks: \(ContinuousClock.now - baselineStart), HMAC: \(baselineCount)")
            XCTAssertEqual(baselineCount, size * 40)
            model.apply(accounts, failed: 0)
            XCTAssertEqual(calls, size)
            let start = ContinuousClock.now
            for _ in 0..<40 {
                clock.advance(0.25)
                model.rebuild()
            }
            print("OTP list: \(size) accounts, 40 mid-step ticks: \(ContinuousClock.now - start), extra HMAC: \(calls - size)")
            XCTAssertEqual(calls, size)
            clock.setWallClock(Date(timeIntervalSince1970: 57))
            model.rebuild()
            XCTAssertEqual(calls, size * 2)
            let next = model.codes.first?.upcomingCode
            clock.advance(3)
            model.rebuild()
            XCTAssertEqual(model.codes.first?.currentCode, next)
            XCTAssertEqual(calls, size * 2)
            clock.setWallClock(Date(timeIntervalSince1970: 10))
            model.rebuild()
            XCTAssertEqual(calls, size * 3)
            var changed = accounts
            changed[0].algorithm = .sha512
            model.apply(changed, failed: 0)
            XCTAssertEqual(calls, size * 3 + 1)
            model.wipe()
            model.apply(changed, failed: 0)
            XCTAssertEqual(calls, size * 4 + 1)
        }
    }

    func testChangingMetadataPreservesHMACAndUpdatesVisibleRows() throws {
        let clock = ManualClock(Date(timeIntervalSince1970: 41))
        var calls = 0
        let model = CodesListModel(clock: clock) { account, date in
            calls += 1
            return account.code(at: date)
        }
        var first = Sample.totp(name: "old")
        let other = Sample.totp(name: "other")
        model.apply([first, other], failed: 0)
        let code = try XCTUnwrap(model.codes.first?.currentCode)
        first.name = "renamed"
        first.issuer = "new issuer"
        first.tags = ["work"]
        first.isFavorite = true
        first.sortOrder = 5
        first.modified_date = clock.now()
        model.apply([other, first], failed: 0)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(model.codes.map(\.id), [other.id, first.id])
        XCTAssertEqual(model.codes.last?.name, first.name)
        XCTAssertEqual(model.codes.last?.currentCode, code)
        model.query = "work"
        XCTAssertEqual(model.visible().map(\.id), [first.id])
        first.secret.append(42)
        model.apply([other, first], failed: 0)
        XCTAssertEqual(calls, 3)
    }

    func testHOTPChangesOnlyWhenCounterOrParametersChange() throws {
        let clock = ManualClock(Date(timeIntervalSince1970: 28))
        var calls = 0
        let model = CodesListModel(clock: clock) { account, date in
            calls += 1
            return account.code(at: date)
        }
        var account = Sample.hotp()
        model.apply([account], failed: 0)
        XCTAssertEqual(calls, 1)
        XCTAssertNil(model.codes.first?.upcomingCode)
        XCTAssertEqual(model.codes.first?.currentCode, account.code(at: clock.now()))
        clock.advance(180)
        model.rebuild()
        account.name = "moved"
        account.period = 60
        model.apply([account], failed: 0)
        XCTAssertEqual(calls, 1)
        account.counter += 1
        model.apply([account], failed: 0)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(model.codes.first?.hotpCounter, account.counter)
        XCTAssertEqual(model.codes.first?.currentCode, account.code(at: clock.now()))
    }

    func testSteamUsesThirtySecondBoundaryAndReusesNextCode() throws {
        let clock = ManualClock(Date(timeIntervalSince1970: 24))
        var calls = 0
        let model = CodesListModel(clock: clock) { account, date in
            calls += 1
            return account.code(at: date)
        }
        var steam = Sample.totp()
        steam.steam = true
        steam.period = 75
        model.apply([steam], failed: 0)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(model.codes.first?.period, 30)
        XCTAssertEqual(model.codes.first?.configuredPeriod, 75)
        clock.advance(1)
        model.rebuild()
        XCTAssertNil(model.codes.first?.upcomingCode)
        clock.advance(0.25)
        model.rebuild()
        let preview = try XCTUnwrap(model.codes.first?.upcomingCode)
        XCTAssertEqual(calls, 2)
        steam.period = 60
        steam.digits = 8
        steam.algorithm = .sha512
        model.apply([steam], failed: 0)
        XCTAssertEqual(calls, 2)
        clock.advance(4.75)
        model.rebuild()
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(model.codes.first?.currentCode, preview)
        XCTAssertEqual(preview, steam.code(at: clock.now()))
        XCTAssertNil(model.codes.first?.upcomingCode)
    }

    func testApplyRebuildSearchAndWipe() {
        let clock = ManualClock(Date(timeIntervalSince1970: 59))
        let model = CodesListModel(clock: clock)
        let account = Sample.totp(name: "Café", issuer: "GitHub")
        var tagged = Sample.totp(name: "other", issuer: "Mail")
        tagged.tags = ["work"]
        model.apply([account, tagged], failed: 2)
        XCTAssertEqual(model.undecryptableCount, 2)
        let expected = OTPCode.totp(secret: account.secret, time: clock.now(), period: account.period, digits: account.digits, algorithm: account.algorithm)
        XCTAssertEqual(model.codes.first { $0.name == "Café" }?.currentCode, expected)
        let before = model.codes.first { $0.name == "Café" }?.currentCode
        model.rebuild()
        XCTAssertEqual(model.codes.first { $0.name == "Café" }?.currentCode, before)
        clock.advance(30)
        model.rebuild()
        XCTAssertNotEqual(model.codes.first { $0.name == "Café" }?.currentCode, before)

        XCTAssertEqual(model.visible().count, 2)
        model.query = "   "
        XCTAssertEqual(model.visible().count, 2)
        model.query = "github"
        XCTAssertEqual(model.visible().map(\.name), ["Café"])
        model.query = "cafe"
        XCTAssertEqual(model.visible().map(\.name), ["Café"])
        model.query = "work"
        XCTAssertEqual(model.visible().map(\.name), ["other"])
        XCTAssertEqual(model.accountData(id: account.id)?.name, "Café")

        model.wipe()
        XCTAssertTrue(model.codes.isEmpty)
        XCTAssertFalse(model.isActive)
        model.setActive(true)
        XCTAssertTrue(model.isActive)
    }

    func testTagAndFavoritesFilteringDoesNotRecomputeHMAC() {
        let clock = ManualClock(Date(timeIntervalSince1970: 40))
        var calls = 0
        let model = CodesListModel(clock: clock) { account, date in
            calls += 1
            return account.code(at: date)
        }

        var github = Sample.totp(name: "alice", issuer: "GitHub")
        github.tags = ["Work", "Dev"]
        github.isFavorite = true
        var mail = Sample.totp(name: "bob", issuer: "Mail")
        mail.tags = ["Work", "Work", " "]
        var bank = Sample.totp(name: "cara", issuer: "Bank")
        bank.tags = ["Finance"]
        bank.isFavorite = true

        model.apply([github, mail, bank], failed: 0)
        XCTAssertEqual(calls, 3)

        let tags = model.availableTags
        XCTAssertEqual(tags.map(\.tag), ["Work", "Dev", "Finance"])
        XCTAssertEqual(tags.map(\.count), [2, 1, 1])
        XCTAssertEqual(model.favoritesCount, 2)

        model.selectedTag = "Work"
        XCTAssertEqual(model.visible().map(\.name), ["alice", "bob"])

        model.selectedTag = "work"
        XCTAssertEqual(model.visible().map(\.name), ["alice", "bob"])

        model.query = "mail"
        XCTAssertEqual(model.visible().map(\.name), ["bob"])

        model.query = ""
        model.showFavoritesOnly = true
        XCTAssertEqual(model.visible().map(\.name), ["alice"])

        model.selectedTag = nil
        XCTAssertEqual(model.visible().map(\.name), ["alice", "cara"])

        XCTAssertEqual(calls, 3, "Filtering must not trigger HMAC recomputation")

        model.wipe()
        XCTAssertNil(model.selectedTag)
        XCTAssertFalse(model.showFavoritesOnly)
        XCTAssertTrue(model.availableTags.isEmpty)
    }
}
