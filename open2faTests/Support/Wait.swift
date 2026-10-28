import XCTest

@MainActor
func waitUntil(timeout: TimeInterval = 2, file: StaticString = #filePath, line: UInt = #line,
               _ condition: @MainActor () -> Bool) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() >= deadline {
            XCTFail("timed out waiting for condition", file: file, line: line)
            return
        }
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(10))
    }
}
