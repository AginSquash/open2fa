import XCTest
@testable import Open2FACore

final class Base32Tests: XCTestCase {
    func testRFC4648Vectors() {
        let pairs = [
            ("MY======", "f"),
            ("MZXQ====", "fo"),
            ("MZXW6===", "foo"),
            ("MZXW6YQ=", "foob"),
            ("MZXW6YTB", "fooba"),
            ("MZXW6YTBOI======", "foobar"),
        ]
        for (encoded, text) in pairs {
            XCTAssertEqual(encoded.base32DecodedData, Data(text.utf8))
            XCTAssertEqual(encoded.replacingOccurrences(of: "=", with: "").base32DecodedData, Data(text.utf8))
            XCTAssertEqual(encoded.lowercased().base32DecodedData, Data(text.utf8))
            XCTAssertEqual(encoded.insertingSpaces.base32DecodedData, Data(text.utf8))
        }
    }

    func testRejectsInvalid() {
        XCTAssertNil("MZXW1".base32DecodedData)
        XCTAssertNil("!!".base32DecodedData)
        XCTAssertNil("".base32DecodedData)
        XCTAssertNil("====".base32DecodedData)
        for invalid in ["A", "ABC", "ABCDEF", "MY=", "MY=======", "M=Y=====", "MZXW6YTB=", "ß"] {
            XCTAssertNil(invalid.base32DecodedData, invalid)
        }
    }

    func testEncodeOmitsPaddingAndRoundTrips() {
        XCTAssertEqual(Data("foobar".utf8).base32EncodedString, "MZXW6YTBOI")
        for length in 1...40 {
            var bytes = Data(count: length)
            for index in 0..<length { bytes[index] = UInt8((index * 17 + 3) & 0xff) }
            let encoded = bytes.base32EncodedString
            XCTAssertFalse(encoded.contains("="))
            XCTAssertEqual(encoded.base32DecodedData, bytes)
        }
    }
}

private extension String {
    var insertingSpaces: String {
        enumerated().map { $0.offset.isMultiple(of: 4) && $0.offset > 0 ? " \($0.element)" : String($0.element) }.joined()
    }
}
