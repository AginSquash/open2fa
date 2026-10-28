import XCTest
@testable import open2fa

@MainActor
final class CodesListModelTests: XCTestCase {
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
}
