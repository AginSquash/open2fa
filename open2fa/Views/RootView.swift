import SwiftUI

struct RootView: View {
    @Bindable var app: AppModel
    @State private var manuallyLocked = false

    var body: some View {
        Group {
            if app.isVaultReady {
                ContentView()
                    .id(app.presentationGeneration)
                    .transition(.opacity)
            } else if app.phase == .unlocked {
                ZStack {
                    CalmColor.canvas.ignoresSafeArea()
                    ProgressView {
                        Text(L10n.Status.openingVault)
                            .font(.body)
                            .foregroundStyle(CalmColor.ink)
                            .multilineTextAlignment(.center)
                    }
                    .tint(CalmColor.ink)
                    .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                    .accessibilityIdentifier(AccessibilityID.listLoading)
                }
            } else {
                LoginView(app: app, automaticallyUnlock: !manuallyLocked)
                    .transition(.opacity)
            }
        }
        .environment(app)
        .defaultAppStorage(app.dependencies.preferences.defaults)
        .alert(L10n.Common.appName, isPresented: Binding(
            get: { app.vaultNotice != nil },
            set: { if !$0 { app.vaultNotice = nil } }
        )) {
            Button(L10n.Common.ok) { app.vaultNotice = nil }
        } message: {
            Text(app.vaultNotice ?? "")
        }
        .alert(L10n.Cloud.title, isPresented: Binding(
            get: { app.cloudConnectionMessage != nil },
            set: { if !$0 { app.cloudConnectionMessage = nil } }
        )) {
            Button(L10n.Common.ok) { app.cloudConnectionMessage = nil }
        } message: {
            Text(app.cloudConnectionMessage ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: .lockVaultRequested)) { _ in
            guard app.phase == .unlocked else { return }
            // A sheet may still contain a draft key. Remove it with the
            // vault instead of animating its dismissal over the lock screen.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                manuallyLocked = true
                app.lock()
            }
        }
        .onChange(of: app.phase) { _, phase in
            if phase == .unlocked { manuallyLocked = false }
        }
        .sheet(isPresented: Binding(get: { app.canPresentBackup }, set: { showing in
            if !showing, app.canPresentBackup { app.pendingImportURL = nil }
        })) {
            if let url = app.pendingImportURL {
                NavigationStack {
                    ImportView(app: app, merge: app.phase == .unlocked, fileURL: url) {
                        if app.pendingImportURL == url { app.pendingImportURL = nil }
                    }
                }
            }
        }

    }
}

extension Notification.Name {
    static let lockVaultRequested = Notification.Name("open2fa.lockVaultRequested")
}
