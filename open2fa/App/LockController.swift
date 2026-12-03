import Foundation

protocol AppClock: Sendable {
    /// Wall clock. OTP codes depend on it; the user can change it.
    func now() -> Date
    /// Seconds on a monotonic clock that keeps counting while the device sleeps.
    /// Lock timeouts use it, so moving the wall clock cannot reopen the vault.
    func uptime() -> TimeInterval
}

struct SystemClock: AppClock {
    private static let origin = ContinuousClock.now

    func now() -> Date { Date() }

    func uptime() -> TimeInterval {
        let elapsed = (ContinuousClock.now - Self.origin).components
        return TimeInterval(elapsed.seconds) + TimeInterval(elapsed.attoseconds) / 1e18
    }
}

final class ManualClock: AppClock, @unchecked Sendable {
    var date: Date
    private(set) var elapsed: TimeInterval = 0
    init(_ date: Date = Date()) { self.date = date }
    func now() -> Date { date }
    func uptime() -> TimeInterval { elapsed }
    /// Real time passes: both clocks move.
    func advance(_ interval: TimeInterval) {
        date.addTimeInterval(interval)
        elapsed += max(0, interval)
    }
    /// The user changes the system clock: only the wall clock moves.
    func setWallClock(_ date: Date) { self.date = date }
}

enum LockPlatform: Sendable {
    case iPhone
    case mac
    static var current: LockPlatform {
        #if targetEnvironment(macCatalyst)
        return .mac
        #else
        return .iPhone
        #endif
    }
}

/// Scene-phase lock. iOS wipes on inactive; Mac wipes only when the window is in the background
/// and locks after the timeout while another app is in front.
@MainActor
final class LockController {
    private let clock: any AppClock
    private let timeout: () -> TimeInterval
    private let platform: LockPlatform
    private let biometricsEnabled: () -> Bool
    private let reauthenticate: () async -> Bool
    private let onWipe: () -> Void
    private let onRestore: () -> Void
    private let onLock: () -> Void

    private var resignUptime: TimeInterval = 0
    private var inForeground = true
    private var plaintextHidden = false

    init(clock: any AppClock, timeout: @escaping () -> TimeInterval, platform: LockPlatform,
         biometricsEnabled: @escaping () -> Bool, reauthenticate: @escaping () async -> Bool,
         onWipe: @escaping () -> Void, onRestore: @escaping () -> Void, onLock: @escaping () -> Void) {
        self.clock = clock
        self.timeout = timeout
        self.platform = platform
        self.biometricsEnabled = biometricsEnabled
        self.reauthenticate = reauthenticate
        self.onWipe = onWipe
        self.onRestore = onRestore
        self.onLock = onLock
        resignUptime = clock.uptime()
    }

    func scenePhaseChanged(_ phase: ScenePhaseShim) {
        switch phase {
        case .active:
            Task { await becameActive() }
        case .inactive:
            if platform == .mac {
                lostFocus()
            } else {
                hidePlaintext()
            }
        case .background:
            hidePlaintext()
        }
    }

    /// Mac: while another app is in front, lock once the timeout elapses. The timer keeps running.
    func tick() {
        guard platform == .mac, !inForeground else { return }
        if timedOut() {
            onLock()
        }
    }

    /// Monotonic time since the app lost focus. A clock that went backwards counts as expired.
    private func timedOut() -> Bool {
        let elapsed = clock.uptime() - resignUptime
        return elapsed < 0 || elapsed > timeout()
    }

    private func lostFocus() {
        resignUptime = clock.uptime()
        inForeground = false
    }

    private func hidePlaintext() {
        resignUptime = clock.uptime()
        inForeground = false
        plaintextHidden = true
        onWipe()
    }

    private func becameActive() async {
        inForeground = true
        if !timedOut() {
            plaintextHidden = false
            onRestore()
            return
        }
        guard biometricsEnabled() else {
            onLock()
            return
        }
        if await reauthenticate() {
            plaintextHidden = false
            onRestore()
        } else {
            onLock()
        }
    }
}

/// SwiftUI's ScenePhase without importing SwiftUI into tests that only need the cases.
enum ScenePhaseShim: Sendable {
    case active, inactive, background
}
