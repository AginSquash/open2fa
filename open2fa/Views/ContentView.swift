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
    }

    @StateObject var core_driver: Core2FA_ViewModel

    @State private var path: [Route] = []
    @State private var query = ""
    @State private var isSearching = false
    @State private var selection: String?
    @State private var pendingDelete: AccountCurrentCode?

    /// Matches name or issuer, ignoring case and diacritics.
    private var visibleCodes: [AccountCurrentCode] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return core_driver.codes }
        return core_driver.codes.filter {
            $0.name.localizedStandardContains(text) || $0.issuer.localizedStandardContains(text)
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                List(visibleCodes, selection: $selection) { c in
                    HStack {
                        if c.type == .TOTP, c.currentCode != nil {
                            TimeLeftView(period: c.period, paused: !core_driver.isActive)
                                .frame(width: 30, height: 30, alignment: .center)
                        }
                        CodePreview(code: c)
                            .padding(.leading, 5)
                    }
                    .tag(c.id)
                    .hoverEffect()
                    .contextMenu {
                        if c.currentCode != nil {
                            Button("Copy", systemImage: "doc.on.doc") { copy(c) }
                        }
                        Button("Edit", systemImage: "square.and.pencil") { path.append(.edit(id: c.id)) }
                        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = c }
                    }
                }
                .onKeyPress(.return) { copySelected() ? .handled : .ignored }
                .onKeyPress(.escape) {
                    guard !query.isEmpty else { return .ignored }
                    query = ""
                    return .handled
                }

                if core_driver.codes.isEmpty {
                    Text("Add your accounts using the button above")
                        .multilineTextAlignment(.center)
                        .font(.title)
                        .foregroundColor(.secondary)
                        .padding()
                } else if visibleCodes.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .safeAreaInset(edge: .top) {
                if core_driver.undecryptableCount > 0 {
                    Text(String(format: NSLocalizedString("%d records could not be opened. They may belong to another vault or a newer version of the app.", comment: ""), core_driver.undecryptableCount))
                        .font(.footnote)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Color.orange)
                }
            }
            .navigationTitle("Open2FA")
            .searchable(text: $query, isPresented: $isSearching,
                        placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Preferences") { path.append(.preferences) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add") { path.append(.add) }
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .preferences:
                    PreferencesView().environmentObject(core_driver)
                case .add:
                    AddCodeView().environmentObject(core_driver)
                case .edit(let id):
                    if let code = core_driver.codes.first(where: { $0.id == id }) {
                        EditCodeView(service: code).environmentObject(core_driver)
                    }
                }
            }
            .background {
                // ⌘C on the selected row (hardware keyboard / Mac). Disabled with no selection so text fields keep their ⌘C.
                Button("Copy code") { _ = copySelected() }
                    .keyboardShortcut("c", modifiers: .command)
                    .disabled(selection == nil || isSearching)
                    .hidden()
            }
        }
        .onAppear(perform: core_driver.syncTimer)
        .blur(radius: core_driver.isActive ? 0 : 5)
        .onReceive(NotificationCenter.default.publisher(for: .focusSearchRequested)) { _ in isSearching = true }
        .onReceive(NotificationCenter.default.publisher(for: .addAccountRequested)) { _ in
            if path.last != .add { path.append(.add) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .preferencesRequested)) { _ in
            if path.last != .preferences { path.append(.preferences) }
        }
        .alert(item: $pendingDelete) { code in
            Alert(title: Text("Are you sure want to delete \(code.name)?"),
                  message: Text("This action is irreversible"),
                  primaryButton: .destructive(Text("Delete")) { core_driver.deleteService(uuid: code.id) },
                  secondaryButton: .cancel())
        }
    }

    private func copy(_ code: AccountCurrentCode) {
        guard let value = code.currentCode else { return }
        SensitivePasteboard.copy(value, lifetime: code.remaining(at: Date()) + 1)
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

extension Notification.Name {
    static let focusSearchRequested = Notification.Name("open2fa.focusSearchRequested")
    static let addAccountRequested = Notification.Name("open2fa.addAccountRequested")
    static let preferencesRequested = Notification.Name("open2fa.preferencesRequested")
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        let core_driver = Core2FA_ViewModel.TestModel
        
        return ContentView(core_driver: core_driver)
    }
}
