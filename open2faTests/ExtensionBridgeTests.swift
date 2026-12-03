import XCTest
@testable import open2fa

@MainActor
final class ExtensionBridgeTests: AppTestCase {
    func testCleanupOfDiscontinuedExtensionFilesIsIdempotent() async throws {
        let files = ["widget.json", "autofill.json"].map { env.folder.appendingPathComponent($0) }
        for file in files { try Data("old metadata".utf8).write(to: file) }
        for _ in 0..<2 {
            try await ExtensionBridge.cleanObsoleteMetadata(in: env.folder, clearIdentities: false)
            for file in files { XCTAssertFalse(FileManager.default.fileExists(atPath: file.path)) }
        }
    }
}
