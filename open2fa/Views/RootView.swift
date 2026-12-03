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
        .defaultAppStorage(app.dependencies.preferences.defaults)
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
        .sheet(isPresented: Binding(get: { app.canPresentBackup }, set: { showing in
            if !showing, app.canPresentBackup { app.pendingImportURL = nil }
        })) {
            if let url = app.pendingImportURL {
                NavigationStack {
                    ImportView(app: app, merge: app.phase == .unlocked, fileURL: url) { _ in app.pendingImportURL = nil }
                }
            }
        }

    }
}

extension Notification.Name {
    static let lockVaultRequested = Notification.Name("open2fa.lockVaultRequested")
    static let scenePhaseDidChange = Notification.Name("open2fa.scenePhaseDidChange")
}
