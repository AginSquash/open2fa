//
//  ContentView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 16.05.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI

struct ContentView: View {
    enum Route: Hashable {
        case preferences
        case add
        case detail(id: String)
        case edit(id: String)
        case importBackup
    }

    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var path: [Route] = []
    @State private var showAddSheet = false
    @State private var addSheetDetent: PresentationDetent = .medium
    @State private var showConflicts = false
    @State private var showSettingsSheet = false
    @State private var editingAccount: AccountCurrentCode?
    @State private var actionError: String?
    @State private var pendingDelete: AccountCurrentCode?

    private var usesSplitWorkspace: Bool {
        #if targetEnvironment(macCatalyst)
        true
        #else
        horizontalSizeClass == .regular
        #endif
    }

    private var splitLayout: SplitWorkspaceView.Layout {
        #if targetEnvironment(macCatalyst)
        .mac
        #else
        .ipad
        #endif
    }

    private var vaultBanners: VaultBannersView? {
        let settings = app.settings
        let warning = app.codes.isActive ? settings?.cloudWarning : nil
        let conflicts = app.codes.isActive ? settings?.conflictCount ?? 0 : 0
        let backupDue = settings?.backupReminder == true
        let unreadable = app.codes.undecryptableCount
        guard warning != nil || conflicts > 0 || backupDue || unreadable > 0 else { return nil }
        return VaultBannersView(
            cloudWarning: warning,
            conflictCount: conflicts,
            showBackupReminder: backupDue,
            undecryptableCount: unreadable,
            onOpenCloudSettings: { showSettingsSheet = true },
            onReviewConflicts: { showConflicts = true },
            onDismissBackup: { settings?.dismissBackupReminder() },
            onOpenBackup: {
                if usesSplitWorkspace { showSettingsSheet = true }
                else { path.append(.preferences) }
            }
        )
    }

    var body: some View {
        Group {
            if usesSplitWorkspace {
                SplitWorkspaceView(
                    layout: splitLayout,
                    banners: vaultBanners,
                    onAdd: { showAddSheet = true },
                    onOpenSettings: { showSettingsSheet = true },
                    onCopy: copy(_:),
                    onAdvanceHOTP: advance(_:),
                    onToggleFavorite: favorite(_:),
                    onEdit: { editingAccount = $0 },
                    onRequestDelete: { pendingDelete = $0 }
                )
            } else {
                NavigationStack(path: $path) {
                    CodesListView(
                        path: $path,
                        banners: vaultBanners,
                        onAdd: { showAddSheet = true },
                        onCopy: copy(_:),
                        onAdvanceHOTP: advance(_:),
                        onToggleFavorite: favorite(_:),
                        onRequestDelete: { pendingDelete = $0 },
                        onMove: move(_:_:)
                    )
                    .navigationDestination(for: Route.self, destination: destination)
                    .background { copyShortcut }
                }
            }
        }
        .tint(CalmColor.ink)
        .onAppear { app.dependencies.sync.pull() }
        .sheet(isPresented: $showConflicts) {
            if app.codes.isActive, let settings = app.settings {
                NavigationStack { CloudConflictsView(settings: settings) }
            }
        }
        .blur(radius: app.codes.isActive ? 0 : 5)
        .sheet(isPresented: $showAddSheet, onDismiss: { addSheetDetent = .medium }) {
            AddMethodSheet(selectedDetent: $addSheetDetent)
                .presentationDetents([.medium, .large], selection: $addSheetDetent)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSettingsSheet) {
            NavigationStack {
                SettingsView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showSettingsSheet = false }
                        }
                    }
            }
        }
        .sheet(item: $editingAccount) { code in
            NavigationStack {
                EditAccountView(service: code, presentedAsSheet: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .addAccountRequested)) { _ in
            showAddSheet = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .preferencesRequested)) { _ in
            if usesSplitWorkspace {
                showSettingsSheet = true
            } else if path.last != .preferences {
                path.append(.preferences)
            }
        }
        .alert("Error", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(actionError ?? "") }
        .alert(item: $pendingDelete) { code in
            Alert(
                title: Text("Are you sure want to delete \(code.name)?"),
                message: Text("This action is irreversible"),
                primaryButton: .destructive(Text("Delete")) { perform { try $0.delete(id: code.id, replacing: code.source) } },
                secondaryButton: .cancel()
            )
        }
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .preferences:
            PreferencesView()
        case .add:
            ManualEntryView()
        case .detail(let id):
            AccountDetailView(accountID: id)
        case .edit(let id):
            if let code = app.codes.codes.first(where: { $0.id == id }) {
                EditAccountView(service: code)
            }
        case .importBackup:
            ImportView(app: app, merge: true, importedSuccessfully: { _ in })
        }
    }

    private var copyShortcut: some View {
        Button("Copy code") { _ = copyFirstMatch() }
            .keyboardShortcut("c", modifiers: .command)
            .disabled(app.codes.visible().count != 1)
            .hidden()
    }

    private func move(_ indices: IndexSet, _ destination: Int) {
        guard app.codes.query.isEmpty, app.codes.selectedTag == nil, !app.codes.showFavoritesOnly else { return }
        var ids = app.codes.visible().map(\.id)
        ids.move(fromOffsets: indices, toOffset: destination)
        perform { try $0.move(idsInOrder: ids) }
    }

    private func perform(_ action: (AccountEditorModel) throws -> Void) {
        do {
            guard let editor = app.editor else { throw AccountEditorError.locked }
            try action(editor)
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func advance(_ id: String) {
        perform { try $0.advanceHOTP(id: id) }
    }

    private func favorite(_ code: AccountCurrentCode) {
        perform { try $0.setFavorite(id: code.id, !code.isFavorite) }
    }

    private func copy(_ code: AccountCurrentCode) -> Date? {
        SensitivePasteboard.copyReturningExpiry(code, at: Date())
    }

    private func copyFirstMatch() -> Bool {
        let matches = app.codes.visible()
        guard matches.count == 1, let target = matches.first else { return false }
        return copy(target) != nil
    }
}

extension Notification.Name {
    static let focusSearchRequested = Notification.Name("open2fa.focusSearchRequested")
    static let addAccountRequested = Notification.Name("open2fa.addAccountRequested")
    static let preferencesRequested = Notification.Name("open2fa.preferencesRequested")
    static let toggleInspectorRequested = Notification.Name("open2fa.toggleInspectorRequested")
    static let selectAllAccountsRequested = Notification.Name("open2fa.selectAllAccountsRequested")
    static let selectPinnedAccountsRequested = Notification.Name("open2fa.selectPinnedAccountsRequested")
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView().environment(AppModel.preview())
    }
}
