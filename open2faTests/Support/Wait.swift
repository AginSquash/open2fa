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

/// Rendezvous for a test and an in-flight operation. Once released, subsequent calls pass through.
@MainActor
final class TestGate {
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func pause() async {
        guard !released else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func waitForArrival(count: Int = 1, file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil(file: file, line: line) { self.waiters.count >= count }
    }

    func release() {
        released = true
        let waiting = waiters
        waiters.removeAll()
        waiting.forEach { $0.resume() }
    }
}
