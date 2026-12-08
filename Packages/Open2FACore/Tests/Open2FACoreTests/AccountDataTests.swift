import XCTest
@testable import Open2FACore

final class AccountDataTests: XCTestCase {
    func testCodeFollowsTypeAndSteamOverrides() {
        let secret = Data("12345678901234567890".utf8)
        let time = Date(timeIntervalSince1970: 59)
        let totp = AccountData(name: "t", issuer: "i", secret: secret, digits: 8)
        XCTAssertEqual(totp.code(at: time), OTPCode.totp(secret: secret, time: time, period: 30, digits: 8, algorithm: .sha1))

        let hotp = AccountData(type: .HOTP, name: "h", issuer: "i", secret: secret, counter: 3)
        XCTAssertEqual(hotp.code(at: time), OTPCode.hotp(secret: secret, counter: 3, digits: 6, algorithm: .sha1))

        var steam = totp
        steam.steam = true
        XCTAssertEqual(steam.code(at: time), OTPCode.steam(secret: secret, time: time))
    }

    func testUpcomingCodeOnlyNearTheEndOfATOTPStep() {
        let account = AccountData(name: "t", issuer: "i", secret: Data([1, 2, 3, 4, 5]))
        XCTAssertNil(account.upcomingCode(at: Date(timeIntervalSince1970: 0)))
        let late = Date(timeIntervalSince1970: 26)
        XCTAssertEqual(account.upcomingCode(at: late), account.code(at: late.addingTimeInterval(30)))
        let hotp = AccountData(type: .HOTP, name: "h", issuer: "i", secret: Data([1, 2, 3, 4, 5]), counter: 1)
        XCTAssertNil(hotp.upcomingCode(at: late))
    }

    func testInvalidDatesAndParametersFailWithoutIntegerConversionTraps() {
        for seconds in [-1, Double.infinity, Double.nan, Double(UInt64.max), Double.greatestFiniteMagnitude] {
            let time = Date(timeIntervalSince1970: seconds)
            var account = AccountData(name: "n", issuer: "", secret: Data([1]), created: time)
            XCTAssertThrowsError(try account.validateOTP())
            XCTAssertNil(account.code(at: time))
            XCTAssertNil(account.upcomingCode(at: time))
            XCTAssertEqual(account.counter(at: time), 0)
            account.steam = true
            XCTAssertNil(account.code(at: time))
        }
        XCTAssertThrowsError(try AccountData(name: " ", issuer: "", secret: Data([1])).validateOTP())
        XCTAssertThrowsError(try AccountData(name: "n", issuer: "", secret: Data()).validateOTP())
        XCTAssertThrowsError(try AccountData(type: .HOTP, name: "n", issuer: "", secret: Data([1]), steam: true).validateOTP())
    }

    func testCounter() {
        var account = AccountData(name: "t", issuer: "i", secret: Data([1]), period: 30)
        XCTAssertEqual(account.counter(at: Date(timeIntervalSince1970: 59)), 1)
        account.period = 0
        XCTAssertEqual(account.counter(at: Date(timeIntervalSince1970: 59)), 59)
    }

    func testSameIdentityIgnoresID() {
        let a = AccountData(id: "1", name: "n", issuer: "i", secret: Data([1]))
        let b = AccountData(id: "2", name: "n", issuer: "i", secret: Data([1]))
        XCTAssertTrue(a.sameIdentity(as: b))
        XCTAssertFalse(a.sameIdentity(as: AccountData(name: "other", issuer: "i", secret: Data([1]))))
        XCTAssertFalse(a.sameIdentity(as: AccountData(name: "n", issuer: "other", secret: Data([1]))))
        XCTAssertFalse(a.sameIdentity(as: AccountData(name: "n", issuer: "i", secret: Data([2]))))
    }

    func testSortFavoritesThenOrderThenDate() {
        let early = Date(timeIntervalSince1970: 1)
        let later = Date(timeIntervalSince1970: 2)
        let favorite = AccountData(name: "f", issuer: "", secret: Data([1]), created: later, isFavorite: true)
        let first = AccountData(name: "a", issuer: "", secret: Data([1]), created: later, sortOrder: 0)
        let second = AccountData(name: "b", issuer: "", secret: Data([1]), created: early, sortOrder: 1)
        XCTAssertEqual([second, first, favorite].sorted().map(\.name), ["f", "a", "b"])
    }

    func testHistoricalAccountKeysAndEnumEncoding() throws {
        for (type, key) in [(OTP_Type.TOTP, "TOTP"), (.HOTP, "HOTP")] {
            let legacy = """
                {"id":"fixed","name":"mail","issuer":"example","secret":"AQI=",
                 "type":{"\(key)":{}},"creation_date":0,"modified_date":1}
                """
            let account = try JSONDecoder().decode(AccountData.self, from: Data(legacy.utf8))
            XCTAssertEqual(account.type, type)
            XCTAssertEqual(account.creation_date, Date(timeIntervalSinceReferenceDate: 0))
            let written = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(account)) as? [String: Any])
            XCTAssertEqual(written["type"] as? [String: [String: String]], [key: [:]])
            XCTAssertEqual(written["algorithm"] as? String, "sha1")
            XCTAssertEqual(written["modified_date"] as? Double, 1)
        }
    }

    func testCodableRoundTripAndLegacyDefaults() throws {
        let created = Date(timeIntervalSince1970: 10)
        let account = AccountData(id: "id", type: .HOTP, name: "n", issuer: "i", secret: Data([9]),
                                  counter: 4, created: created, digits: 8, period: 60, algorithm: .sha256,
                                  sortOrder: 3, isFavorite: true, tags: ["work"], steam: true, icon: "github")
        let data = try JSONEncoder().encode(account)
        let decoded = try JSONDecoder().decode(AccountData.self, from: data)
        XCTAssertEqual(decoded.digits, 8)
        XCTAssertEqual(decoded.period, 60)
        XCTAssertEqual(decoded.algorithm, .sha256)
        XCTAssertEqual(decoded.sortOrder, 3)
        XCTAssertTrue(decoded.isFavorite)
        XCTAssertEqual(decoded.tags, ["work"])
        XCTAssertTrue(decoded.steam)
        XCTAssertEqual(decoded.counter, 4)
        XCTAssertEqual(decoded.icon, "github")

        var iconChanged = decoded
        iconChanged.icon = "google"
        XCTAssertNotEqual(decoded, iconChanged)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["digits", "period", "algorithm", "sortOrder", "isFavorite", "tags", "steam", "counter", "icon"] {
            object.removeValue(forKey: key)
        }
        let stripped = try JSONSerialization.data(withJSONObject: object)
        let old = try JSONDecoder().decode(AccountData.self, from: stripped)
        XCTAssertEqual(old.digits, 6)
        XCTAssertEqual(old.period, 30)
        XCTAssertEqual(old.algorithm, .sha1)
        XCTAssertEqual(old.sortOrder, 0)
        XCTAssertFalse(old.isFavorite)
        XCTAssertEqual(old.tags, [])
        XCTAssertFalse(old.steam)
        XCTAssertEqual(old.counter, 0)
        XCTAssertNil(old.icon)
    }

    func testLegacyCoreAccount() {
        let totp = CoreOpen2FA_AccountData(type: .TOTP, name: "alice", issuer: "GitHub", secret: "JBSWY3DPEHPK3PXP")
        let converted = AccountData(totp)
        XCTAssertEqual(converted?.secret, "JBSWY3DPEHPK3PXP".base32DecodedData)
        XCTAssertEqual(converted?.type, .TOTP)
        let hotp = CoreOpen2FA_AccountData(type: .HOTP, name: "h", secret: "JBSWY3DPEHPK3PXP", counter: 9)
        XCTAssertEqual(AccountData(hotp)?.counter, 9)
        XCTAssertNil(AccountData(CoreOpen2FA_AccountData(name: "bad", secret: "!!!!")))
    }
}
