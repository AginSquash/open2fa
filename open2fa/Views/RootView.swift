//
//  RootView.swift
//  open2fa
//
//  Single owner of the unlocked session. Locking drops the session (and its key) and shows the login screen.
//

import SwiftUI
import Combine

@MainActor
final class SessionController: ObservableObject {
    @Published private(set) var core: Core2FA_ViewModel?
    private var lockSubscription: AnyCancellable?

    func unlock(with core: Core2FA_ViewModel) {
        lockSubscription = core.lockRequested.sink { [weak self] in
            self?.drop()
        }
        withAnimation { self.core = core }
    }

    func lock() {
        core?.lock()
        drop()
    }

    private func drop() {
        lockSubscription = nil
        withAnimation { core = nil }
    }
}

struct RootView: View {
    @StateObject private var session = SessionController()

    var body: some View {
        Group {
            if let core = session.core {
                ContentView(core_driver: core)
                    .transition(.opacity)
            } else {
                LoginView(onUnlock: session.unlock)
                    .transition(.opacity)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .lockVaultRequested)) { _ in
            session.lock()
        }
    }
}

extension Notification.Name {
    /// Posted by the menu command (⌘L).
    static let lockVaultRequested = Notification.Name("open2fa.lockVaultRequested")
}
