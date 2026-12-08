import XCTest
@testable import open2fa

final class PasswordPolicyTests: XCTestCase {
    func testRejectionReasons() {
        XCTAssertEqual(PasswordPolicy.rejectionReason("short-pass"), "Password must be at least 12 characters")
        XCTAssertEqual(PasswordPolicy.rejectionReason(String(repeating: "a", count: 11)), "Password must be at least 12 characters")
        XCTAssertEqual(PasswordPolicy.rejectionReason("aaaaaaaaaaab"), "Password is too simple")
        XCTAssertEqual(PasswordPolicy.rejectionReason("PasswordPassword"), "Password is too common")
        XCTAssertNil(PasswordPolicy.rejectionReason("correct horse battery"))
        let emoji = "😀😁😂🤣🎉🎈🌟✨🔥💧🍀🌸"
        XCTAssertGreaterThanOrEqual(emoji.count, 12)
        XCTAssertNil(PasswordPolicy.rejectionReason(emoji))
    }

    func testStructuredEvaluationAndStrengthLevels() {
        let empty = PasswordPolicy.evaluate("")
        XCTAssertFalse(empty.hasMinLength)
        XCTAssertFalse(empty.hasEnoughUniqueChars)
        XCTAssertTrue(empty.isNotCommon)
        XCTAssertFalse(empty.isValid)
        XCTAssertEqual(empty.strengthLevel, 0)

        let short = PasswordPolicy.evaluate("abc123")
        XCTAssertFalse(short.hasMinLength)
        XCTAssertTrue(short.hasEnoughUniqueChars)
        XCTAssertTrue(short.isNotCommon)
        XCTAssertEqual(short.strengthLevel, 1)

        let eleven = PasswordPolicy.evaluate("abcdefghijk")
        XCTAssertFalse(eleven.hasMinLength)
        XCTAssertTrue(eleven.hasEnoughUniqueChars)
        XCTAssertTrue(eleven.isNotCommon)
        XCTAssertEqual(eleven.strengthLevel, 2)

        let repetitive = PasswordPolicy.evaluate("aaaaaaaaaaab")
        XCTAssertTrue(repetitive.hasMinLength)
        XCTAssertFalse(repetitive.hasEnoughUniqueChars)
        XCTAssertTrue(repetitive.isNotCommon)
        XCTAssertFalse(repetitive.isValid)
        XCTAssertEqual(repetitive.strengthLevel, 1)

        let banned = PasswordPolicy.evaluate("PasswordPassword")
        XCTAssertTrue(banned.hasMinLength)
        XCTAssertTrue(banned.hasEnoughUniqueChars)
        XCTAssertFalse(banned.isNotCommon)
        XCTAssertFalse(banned.isValid)
        XCTAssertEqual(banned.strengthLevel, 1)

        let goodTwelve = PasswordPolicy.evaluate("abcdefghijkl")
        XCTAssertTrue(goodTwelve.isValid)
        XCTAssertEqual(goodTwelve.strengthLevel, 3)

        let strong = PasswordPolicy.evaluate("correct horse battery")
        XCTAssertTrue(strong.isValid)
        XCTAssertEqual(strong.strengthLevel, 4)

        let cyrillic = PasswordPolicy.evaluate("длинный пароль 2026")
        XCTAssertTrue(cyrillic.isValid)
        XCTAssertEqual(cyrillic.strengthLevel, 4)

        let emoji = PasswordPolicy.evaluate("😀😁😂🤣🎉🎈🌟✨🔥💧🍀🌸")
        XCTAssertTrue(emoji.isValid)
        XCTAssertGreaterThanOrEqual(emoji.strengthLevel, 3)
    }
}
