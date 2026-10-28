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
}
