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
        case edit(id: String)
        case importBackup
    }

    @Environment(AppModel.self) private var app

    @State private var path: [Route] = []
    @State private var query = ""
    @State private var isSearching = false
    @State private var selection: String?
    @State private var actionError: String?
    @State private var pendingDelete: AccountCurrentCode?

    private var visibleCodes: [AccountCurrentCode] {
        let text = query.trimmingCharacters(in: .whitespaces)
        let codes = app.codes.codes
        guard !text.isEmpty else { return codes }
        return codes.filter {
            $0.name.localizedStandardContains(text) || $0.issuer.localizedStandardContains(text)
                || $0.tags.contains { $0.localizedStandardContains(text) }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            accountList
                .safeAreaInset(edge: .top) { banners }
                .navigationTitle("Open2FA")
                .searchable(text: $query, isPresented: $isSearching,
                            placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
                .toolbar { toolbar }
                .navigationDestination(for: Route.self, destination: destination)
                .background { copyShortcut }
        }
        .onAppear { app.dependencies.sync.pull() }
        .blur(radius: app.codes.isActive ? 0 : 5)
        .onReceive(NotificationCenter.default.publisher(for: .focusSearchRequested)) { _ in isSearching = true }
        .onReceive(NotificationCenter.default.publisher(for: .addAccountRequested)) { _ in
            if path.last != .add { path.append(.add) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .preferencesRequested)) { _ in
            if path.last != .preferences { path.append(.preferences) }
        }
        .alert("Error", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(actionError ?? "") }
        .alert(item: $pendingDelete) { code in
            Alert(title: Text("Are you sure want to delete \(code.name)?"),
                  message: Text("This action is irreversible"),
                  primaryButton: .destructive(Text("Delete")) { perform { try $0.delete(id: code.id) } },
                  secondaryButton: .cancel())
        }
    }

    private var accountList: some View {
        ZStack {
            List(selection: $selection) {
                ForEach(visibleCodes) { code in
                    CodeRow(code: code, paused: !app.codes.isActive, favorite: code.isFavorite)
                        .tag(code.id)
                        .hoverEffect()
                        .contextMenu { rowMenu(code) }
                }
                .onMove(perform: move)
            }
            .onKeyPress(.return) { copySelected() ? .handled : .ignored }
            .onKeyPress(.escape) {
                guard !query.isEmpty else { return .ignored }
                query = ""
                return .handled
            }

            if app.codes.codes.isEmpty {
                Text("Add your accounts using the button above")
                    .accessibilityIdentifier("list.empty")
                    .multilineTextAlignment(.center)
                    .font(.title)
                    .foregroundColor(.secondary)
                    .padding()
            } else if visibleCodes.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
    }

    private var banners: some View {
        VStack(spacing: 0) {
            if app.settings?.backupReminder == true {
                HStack {
                    Text("Export a backup. iCloud sync is off.")
                        .font(.footnote)
                        .accessibilityIdentifier("list.backupBanner")
                    Spacer()
                    Button("Dismiss") { app.settings?.dismissBackupReminder() }
                        .accessibilityIdentifier("list.backupDismiss")
                        .font(.footnote)
                }
                .padding(10)
                .background(Color.yellow.opacity(0.35))
            }
            if app.codes.undecryptableCount > 0 {
                Text(undecryptableBanner)
                    .accessibilityIdentifier("list.undecryptableBanner")
                    .font(.footnote)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color.orange)
            }
        }
    }

    private var undecryptableBanner: String {
        String(format: String(localized: "%d records could not be opened. They may belong to another vault or a newer version of the app."), app.codes.undecryptableCount)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Preferences") { path.append(.preferences) }
                .accessibilityIdentifier("list.preferences")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Add") { path.append(.add) }
                .accessibilityIdentifier("list.add")
        }
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .preferences:
            PreferencesView()
        case .add:
            AddCodeView()
        case .edit(let id):
            if let code = app.codes.codes.first(where: { $0.id == id }) {
                EditCodeView(service: code)
            }
        case .importBackup:
            ImportView(app: app, merge: true, importedSuccessfully: { _ in })
        }
    }

    private var copyShortcut: some View {
        Button("Copy code") { _ = copySelected() }
            .keyboardShortcut("c", modifiers: .command)
            .disabled(selection == nil || isSearching)
            .hidden()
    }

    private func move(_ indices: IndexSet, _ destination: Int) {
        guard query.isEmpty else { return }
        var ids = visibleCodes.map(\.id)
        ids.move(fromOffsets: indices, toOffset: destination)
        perform { try $0.move(idsInOrder: ids) }
    }

    @ViewBuilder
    private func rowMenu(_ code: AccountCurrentCode) -> some View {
        if code.currentCode != nil {
            Button("Copy", systemImage: "doc.on.doc") { copy(code) }
                .accessibilityIdentifier("menu.copy")
        }
        if code.type == .HOTP {
            Button("Next code", systemImage: "arrow.clockwise") { advance(code.id) }
                .accessibilityIdentifier("menu.next")
        }
        Button(code.isFavorite ? "Unfavorite" : "Favorite", systemImage: code.isFavorite ? "star.slash" : "star") {
            favorite(code)
        }
        .accessibilityIdentifier("menu.favorite")
        Button("Edit", systemImage: "square.and.pencil") { path.append(.edit(id: code.id)) }
            .accessibilityIdentifier("menu.edit")
        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = code }
            .accessibilityIdentifier("menu.delete")
    }

    private func perform(_ action: (AccountEditorModel) throws -> Void) {
        do {
            guard let editor = app.editor else { throw AccountEditorError.locked }
            try action(editor)
        } catch { actionError = error.localizedDescription }
    }

    private func advance(_ id: String) {
        perform { try $0.advanceHOTP(id: id) }
    }

    private func favorite(_ code: AccountCurrentCode) {
        perform { try $0.setFavorite(id: code.id, !code.isFavorite) }
    }

    private func copy(_ code: AccountCurrentCode) {
        SensitivePasteboard.copy(code, at: Date())
    }

    /// With a single search result and nothing selected, Return copies it.
    private func copySelected() -> Bool {
        let target = selection.flatMap { id in visibleCodes.first { $0.id == id } }
            ?? (visibleCodes.count == 1 && !query.isEmpty ? visibleCodes.first : nil)
        guard let target else { return false }
        copy(target)
        return true
    }
}

struct CodeRow: View {
    let code: AccountCurrentCode
    var paused: Bool
    var favorite: Bool

    var body: some View {
        HStack {
            Image(systemName: IssuerIcon.symbol(for: code.issuer))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            if code.type == .TOTP, code.currentCode != nil {
                TimeLeftView(period: code.period, paused: paused)
                    .frame(width: 30, height: 30)
            }
            CodePreview(code: code)
            if favorite {
                Image(systemName: "star.fill")
                    .font(.caption)
                    .foregroundStyle(.yellow)
            }
        }
        .accessibilityIdentifier("row.\(code.issuer).\(code.name)")
    }
}

extension Notification.Name {
    static let focusSearchRequested = Notification.Name("open2fa.focusSearchRequested")
    static let addAccountRequested = Notification.Name("open2fa.addAccountRequested")
    static let preferencesRequested = Notification.Name("open2fa.preferencesRequested")
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView().environment(AppModel.preview())
    }
}
