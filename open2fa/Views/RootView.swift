import SwiftUI

struct RootView: View {
    @Bindable var app: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if app.phase == .unlocked {
                ContentView()
                    .id(app.presentationGeneration)
                    .transition(.opacity)
            } else {
                LoginView(app: app)
                    .transition(.opacity)
            }
        }
        .environment(app)
        .alert("iCloud", isPresented: Binding(
            get: { app.cloudConnectionMessage != nil },
            set: { if !$0 { app.cloudConnectionMessage = nil } }
        )) {
            Button("OK") { app.cloudConnectionMessage = nil }
        } message: {
            Text(app.cloudConnectionMessage ?? "")
        }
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
