import SwiftUI

struct RootView: View {
    @Bindable var app: AppModel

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
        .alert("Open2FA", isPresented: Binding(
            get: { app.vaultNotice != nil },
            set: { if !$0 { app.vaultNotice = nil } }
        )) {
            Button("OK") { app.vaultNotice = nil }
        } message: {
            Text(app.vaultNotice ?? "")
        }
        .alert("iCloud", isPresented: Binding(
            get: { app.cloudConnectionMessage != nil },
            set: { if !$0 { app.cloudConnectionMessage = nil } }
        )) {
            Button("OK") { app.cloudConnectionMessage = nil }
        } message: {
            Text(app.cloudConnectionMessage ?? "")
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
}
