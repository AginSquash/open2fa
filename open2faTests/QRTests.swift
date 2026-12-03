import XCTest
@testable import open2fa

final class QRTests: XCTestCase {
    func testRenderThenDecodeRoundTrip() throws {
        let uri = try OTPAuthURL(name: "alice", issuer: "Acme", secret: "JBSWY3DPEHPK3PXP", digits: 8, period: 60, algorithm: .sha256).uri
        let image = try XCTUnwrap(QRImageDecoder.render(uri))
        XCTAssertEqual(QRImageDecoder.decode(image), [uri])
    }

    func testImageWithoutQRYieldsNothing() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100))
        let blank = renderer.image { $0.fill(CGRect(x: 0, y: 0, width: 100, height: 100)) }
        XCTAssertTrue(QRImageDecoder.decode(blank).isEmpty)
    }

    func testGarbageBytesAndEmptyPayload() {
        XCTAssertEqual(QRImageDecoder.decode(data: Data([0, 1, 2, 3])), [])
        _ = QRImageEncoder.image(for: "")
    }
}
