import Foundation

protocol AppClock: Sendable {
    func now() -> Date
}

struct SystemClock: AppClock {
    func now() -> Date { Date() }
}

final class ManualClock: AppClock, @unchecked Sendable {
    var date: Date
    init(_ date: Date = Date()) { self.date = date }
    func now() -> Date { date }
    func advance(_ interval: TimeInterval) { date.addTimeInterval(interval) }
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

    private var resignDate = Date()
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
        resignDate = clock.now()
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
        if clock.now() > resignDate.addingTimeInterval(timeout()) {
            onLock()
        }
    }

    private func lostFocus() {
        resignDate = clock.now()
        inForeground = false
    }

    private func hidePlaintext() {
        resignDate = clock.now()
        inForeground = false
        plaintextHidden = true
        onWipe()
    }

    private func becameActive() async {
        inForeground = true
        let deadline = resignDate.addingTimeInterval(timeout())
        if clock.now() <= deadline {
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
