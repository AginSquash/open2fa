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
    @State private var showConflicts = false
    @State private var panel: Panel?
    @State private var pendingPanel: Panel?
    @State private var waitingForKeyboard = false
    @State private var editingAccount: AccountCurrentCode?
    @State private var actionError: String?
    @State private var pendingDelete: AccountCurrentCode?
    @FocusState private var isSearchFocused: Bool

    private enum Panel: Identifiable {
        case add, settings
        var id: Self { self }
    }

    private var presentingSheet: Bool { pendingPanel != nil || panel != nil || showConflicts || editingAccount != nil }

    private var usesSplitWorkspace: Bool {
        // On a large iPhone rotation can promote the window to regular width.
        // Replacing an active stack would discard drafts in its destinations
        // and any sheets they presented. Switch layouts back at the list.
        path.isEmpty && (CalmLayout.usesDesktopLayout || horizontalSizeClass == .regular)
    }

    private var vaultBanners: VaultBannersView? {
        let settings = app.settings
        let warning = app.codes.isActive ? settings?.cloudWarning : nil
        let conflicts = app.codes.isActive ? settings?.conflictCount ?? 0 : 0
        let unreadable = app.codes.undecryptableCount
        // With the keyboard open the reminder can fill the whole results area
        // at accessibility sizes. Keep urgent sync and unreadable-record warnings.
        let backupDue = unreadable == 0 && app.codes.query.isEmpty && settings?.backupReminder == true
        guard warning != nil || conflicts > 0 || backupDue || unreadable > 0 else { return nil }
        return VaultBannersView(
            cloudWarning: warning,
            conflictCount: conflicts,
            showBackupReminder: backupDue,
            undecryptableCount: unreadable,
            onOpenCloudSettings: presentSettingsSheet,
            onReviewConflicts: { showConflicts = true },
            onDismissBackup: { settings?.dismissBackupReminder() },
            onOpenBackup: {
                if usesSplitWorkspace { presentSettingsSheet() }
                else { path.append(.preferences) }
            }
        )
    }

    var body: some View {
        Group {
            if usesSplitWorkspace {
                SplitWorkspaceView(
                    layout: CalmLayout.usesDesktopLayout ? .mac : .ipad,
                    isSearchFocused: $isSearchFocused,
                    sheetPresented: presentingSheet,
                    banners: vaultBanners,
                    onAdd: presentAddSheet,
                    onOpenSettings: presentSettingsSheet,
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
                        isSearchFocused: $isSearchFocused,
                        sheetPresented: presentingSheet,
                        banners: vaultBanners,
                        onAdd: presentAddSheet,
                        onCopy: copy(_:),
                        onAdvanceHOTP: advance(_:),
                        onToggleFavorite: favorite(_:),
                        onRequestDelete: { pendingDelete = $0 },
                        onMove: move(_:_:)
                    )
                    .navigationDestination(for: Route.self, destination: destination)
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
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            // Ignore the end of a previous keyboard transition still in flight.
            if pendingPanel != nil { waitingForKeyboard = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
            if waitingForKeyboard { finishPresentation() }
        }
        .task(id: pendingPanel) {
            // If a hardware keyboard is already docked there may be no hide event.
            guard pendingPanel != nil else { return }
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { finishPresentation() }
        }
        .sheet(item: $panel) { item in
            switch item {
            case .add:
                // Catalyst can host this sheet outside the original view hierarchy
                // when ⌘N is invoked while the search field has focus.
                AddMethodSheet(inWorkspace: usesSplitWorkspace)
                    .environment(app)
                    .defaultAppStorage(app.dependencies.preferences.defaults)
            case .settings:
                NavigationStack {
                    SettingsView()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(L10n.Common.done) { panel = nil }
                            }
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
            presentAddSheet()
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearchRequested)) { _ in
            // Menu commands also arrive while a different screen is accepting input.
            guard path.isEmpty, !presentingSheet else { return }
            isSearchFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .preferencesRequested)) { _ in
            guard !presentingSheet else { return }
            if usesSplitWorkspace {
                presentSettingsSheet()
            } else if path.last != .preferences {
                path.append(.preferences)
            }
        }
        .alert(L10n.Common.error, isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button(L10n.Common.ok, role: .cancel) {}
        } message: { Text(actionError ?? "") }
        .alert(item: $pendingDelete) { code in
            Alert(
                title: Text(L10n.Account.confirmDelete(code.name)),
                message: Text(L10n.Account.irreversible),
                primaryButton: .destructive(Text(L10n.Common.delete)) { perform { try $0.delete(id: code.id, replacing: code.source) } },
                secondaryButton: .cancel()
            )
        }
    }

    private func presentAddSheet() { present(.add) }
    private func presentSettingsSheet() { present(.settings) }

    private func present(_ item: Panel) {
        guard !presentingSheet else { return }
        // An iPad shortcut can arrive while the software keyboard is still
        // switching input devices. Let it finish hiding before showing a sheet.
        let waitForKeyboard = isSearchFocused && UIDevice.current.userInterfaceIdiom == .pad && !CalmLayout.usesDesktopLayout
        isSearchFocused = false
        if waitForKeyboard {
            pendingPanel = item
        } else {
            panel = item
        }
    }

    private func finishPresentation() {
        guard let item = pendingPanel else { return }
        waitingForKeyboard = false
        pendingPanel = nil
        panel = item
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
            ImportView(app: app, merge: true)
        }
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
