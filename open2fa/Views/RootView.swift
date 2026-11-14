import SwiftUI

struct RootView: View {
    @Bindable var app: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if app.phase == .unlocked {
                ContentView()
                    .transition(.opacity)
            } else {
                LoginView(app: app)
                    .transition(.opacity)
            }
        }
        .environment(app)
        .onChange(of: scenePhase) { _, phase in
            app.noteScenePhase(phase)
        }
        .onReceive(NotificationCenter.default.publisher(for: .scenePhaseDidChange)) { note in
            if let phase = note.object as? ScenePhase {
                app.noteScenePhase(phase)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .lockVaultRequested)) { _ in
            app.lock()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openBackupRequested)) { note in
            if let url = note.object as? URL {
                app.pendingImportURL = url
            }
        }
    }
}

extension Notification.Name {
    static let lockVaultRequested = Notification.Name("open2fa.lockVaultRequested")
    static let scenePhaseDidChange = Notification.Name("open2fa.scenePhaseDidChange")
    static let openBackupRequested = Notification.Name("open2fa.openBackupRequested")
}
