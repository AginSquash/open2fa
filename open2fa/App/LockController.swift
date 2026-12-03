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

    private var resignUptime: TimeInterval?
    private var phase = ScenePhaseShim.active
    private var plaintextHidden = false
    private var authenticationID: UUID?
    private var authenticatedWhileInactive = false
    private var locked = false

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
    }

    func scenePhaseChanged(_ phase: ScenePhaseShim) {
        guard !locked, self.phase != phase else { return }
        self.phase = phase
        switch phase {
        case .active:
            becameActive()
        case .inactive, .background:
            if resignUptime == nil { resignUptime = clock.uptime() }
            if phase == .background {
                authenticationID = nil
                authenticatedWhileInactive = false
            }
            if (platform == .iPhone || phase == .background), !plaintextHidden {
                plaintextHidden = true
                onWipe()
            }
        }
    }

    /// Catalyst retains its visible window on loss of focus; its running timer enforces expiry.
    func tick() {
        guard platform == .mac, phase != .active, !locked, timedOut() else { return }
        lockOnce()
    }

    var remainingGrace: TimeInterval {
        guard let resignUptime else { return 0 }
        let duration = timeout()
        let elapsed = clock.uptime() - resignUptime
        guard duration.isFinite, elapsed.isFinite, elapsed >= 0 else { return 0 }
        return max(0, duration - elapsed)
    }

    private func timedOut() -> Bool { resignUptime != nil && remainingGrace == 0 }

    private func becameActive() {
        guard resignUptime != nil, authenticationID == nil else { return }
        if authenticatedWhileInactive || !timedOut() {
            restore()
            return
        }
        // A sleeping Mac may never have delivered the last inactive timer tick. Close the
        // still-visible session synchronously, exactly as tick() would have done.
        if platform == .mac, !plaintextHidden { lockOnce(); return }
        guard biometricsEnabled() else { lockOnce(); return }
        let id = UUID()
        authenticationID = id
        Task { [weak self] in
            guard let self else { return }
            let accepted = await reauthenticate()
            guard authenticationID == id, !locked else { return }
            authenticationID = nil
            guard accepted else { lockOnce(); return }
            // A system authentication dialog can briefly make the scene inactive.
            if phase == .active { restore() } else { authenticatedWhileInactive = true }
        }
    }

    private func restore() {
        resignUptime = nil
        authenticatedWhileInactive = false
        plaintextHidden = false
        onRestore()
    }

    private func lockOnce() {
        guard !locked else { return }
        locked = true
        authenticationID = nil
        onLock()
    }
}

/// SwiftUI's ScenePhase without importing SwiftUI into tests that only need the cases.
enum ScenePhaseShim: Sendable {
    case active, inactive, background
}
