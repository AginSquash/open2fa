import XCTest
@testable import open2fa

final class CodeFormatterTests: XCTestCase {
    func testGroupedNumericAndSteamCodes() {
        XCTAssertEqual(CodeFormatter.display("123456"), "123 456")
        XCTAssertEqual(CodeFormatter.display("1234567"), "123 4567")
        XCTAssertEqual(CodeFormatter.display("12345678"), "1234 5678")
        XCTAssertEqual(CodeFormatter.display("R4M7K", isSteam: true), "R4M7K")
        XCTAssertEqual(CodeFormatter.display("12345", isSteam: false), "12345")
    }

    func testMaskedCodesWhenHidden() {
        XCTAssertEqual(CodeFormatter.display("123456", hidden: true), "••• •••")
        XCTAssertEqual(CodeFormatter.display("1234567", hidden: true), "••• ••••")
        XCTAssertEqual(CodeFormatter.display("12345678", hidden: true), "•••• ••••")
        XCTAssertEqual(CodeFormatter.display("R4M7K", isSteam: true, hidden: true), "•••••")
    }

    func testUnavailableAndEmptyCodes() {
        XCTAssertEqual(CodeFormatter.display(nil, unavailableText: "Unavailable"), "Unavailable")
        XCTAssertEqual(CodeFormatter.display("", unavailableText: "Unavailable"), "Unavailable")
        XCTAssertEqual(CodeFormatter.display(nil, hidden: true, unavailableText: "Unavailable"), "Unavailable")
    }

    func testAccessibilityValueSpellingAndHidden() {
        XCTAssertEqual(CodeFormatter.accessibilityValue("949423", hidden: false), "9 4 9 4 2 3")
        XCTAssertEqual(CodeFormatter.accessibilityValue("R4M7K", hidden: false), "R 4 M 7 K")
        XCTAssertEqual(CodeFormatter.accessibilityValue("949423", hidden: true, hiddenText: "Hidden"), "Hidden")
        XCTAssertEqual(CodeFormatter.accessibilityValue(nil, hidden: false, hiddenText: "Hidden"), "Hidden")
        XCTAssertEqual(CodeFormatter.accessibilityValue("", hidden: false, hiddenText: "Hidden"), "Hidden")
    }

    func testUpcomingCodeFormatting() {
        XCTAssertEqual(CodeFormatter.upcomingDisplay("482103"), "→ 482 103")
        XCTAssertEqual(CodeFormatter.upcomingDisplay("R4M7K", isSteam: true), "→ R4M7K")
        XCTAssertNil(CodeFormatter.upcomingDisplay("482103", hidden: true))
        XCTAssertNil(CodeFormatter.upcomingDisplay(nil))
        XCTAssertNil(CodeFormatter.upcomingDisplay(""))
    }

    func testGroupedBase32Secret() {
        XCTAssertEqual(CodeFormatter.groupedSecret("jbswy3dpehpk3pxp"), "JBSW Y3DP EHPK 3PXP")
        XCTAssertEqual(CodeFormatter.groupedSecret("JBSW Y3DP"), "JBSW Y3DP")
        XCTAssertEqual(CodeFormatter.groupedSecret("   "), "")
    }
}
