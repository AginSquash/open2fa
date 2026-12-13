import SwiftUI

/// Adaptive Split View workspace for iPadOS (`Col 18`) and Mac Catalyst (`Col 19`) with sidebar,
/// card grid, toolbar, keyboard shortcuts, and on-demand `.inspector` (`⌘I`).
struct SplitWorkspaceView: View {
    enum Layout {
        case ipad
        case mac

        var sidebarWidth: CGFloat {
            switch self {
            case .ipad: CalmLayout.ipadSidebarWidth
            case .mac: CalmLayout.macSidebarWidth
            }
        }

        var gridColumns: [GridItem] {
            switch self {
            case .ipad:
                [GridItem(.adaptive(minimum: 250), spacing: 12)]
            case .mac:
                [GridItem(.adaptive(minimum: 340), spacing: 10)]
            }
        }
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let layout: Layout
    let onAdd: () -> Void
    let onOpenSettings: () -> Void
    let onCopy: (AccountCurrentCode) -> Date?
    let onAdvanceHOTP: (String) -> Void
    let onToggleFavorite: (AccountCurrentCode) -> Void
    let onEdit: (AccountCurrentCode) -> Void
    let onRequestDelete: (AccountCurrentCode) -> Void

    @State private var selectedID: String?
    @State private var showInspector = false
    @State private var copiedID: String?
    @State private var toastExpiry: Date?
    @State private var copiedClearTask: Task<Void, Never>?
    @State private var toastClearTask: Task<Void, Never>?
    @FocusState private var isSearchFocused: Bool

    private var visibleCodes: [AccountCurrentCode] {
        app.codes.visible()
    }

    private var workspaceTitle: String {
        if let tag = app.codes.selectedTag, !tag.isEmpty {
            return tag
        }
        if app.codes.showFavoritesOnly {
            return String(localized: "Pinned")
        }
        return String(localized: "All accounts")
    }

    private var queryBinding: Binding<String> {
        Binding(
            get: { app.codes.query },
            set: { app.codes.query = $0 }
        )
    }

    var body: some View {
        GeometryReader { geo in
            let showSidebar = geo.size.width >= 680
            let sidebarWidth: CGFloat = typeSize.isAccessibilitySize ? min(320, geo.size.width * 0.39) : layout.sidebarWidth

            HStack(spacing: 0) {
                if showSidebar {
                    WorkspaceSidebarView(
                        width: sidebarWidth,
                        onOpenSettings: onOpenSettings
                    )
                }

                workspaceMain(showCompactSettingsButton: !showSidebar, width: geo.size.width - (showSidebar ? sidebarWidth : 0))
            }
        }
        .background(CalmColor.canvas.ignoresSafeArea())
        .inspector(isPresented: $showInspector) {
            inspectorContent
                .inspectorColumnWidth(min: 300, ideal: 340, max: 400)
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearchRequested)) { _ in
            isSearchFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleInspectorRequested)) { _ in
            toggleInspector()
        }
        .onReceive(NotificationCenter.default.publisher(for: .selectAllAccountsRequested)) { _ in
            app.codes.showFavoritesOnly = false
            app.codes.selectedTag = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .selectPinnedAccountsRequested)) { _ in
            app.codes.showFavoritesOnly = true
            app.codes.selectedTag = nil
        }
        .onKeyPress(.return) {
            guard copySelectedOrSingle() else { return .ignored }
            return .handled
        }
        .onKeyPress(.escape) {
            if !app.codes.query.isEmpty {
                app.codes.query = ""
                return .handled
            }
            if showInspector {
                showInspector = false
                return .handled
            }
            return .ignored
        }
        .background {
            Button("Copy code") { _ = copySelectedOrSingle() }
                .keyboardShortcut("c", modifiers: .command)
                .disabled(isSearchFocused || (selectedID == nil && visibleCodes.count != 1))
                .hidden()
        }
        .onDisappear {
            copiedClearTask?.cancel()
            toastClearTask?.cancel()
            copiedClearTask = nil
            toastClearTask = nil
            copiedID = nil
            toastExpiry = nil
        }
    }

    private func workspaceMain(showCompactSettingsButton: Bool, width: CGFloat) -> some View {
        let list = app.codes.presentation
        return VStack(spacing: 0) {
            workspaceToolbar(showCompactSettingsButton: showCompactSettingsButton, countdown: list.countdown,
                             stacked: typeSize.isAccessibilitySize || width < 510)

            ZStack(alignment: .bottom) {
                gridScrollView(list, sidebarHidden: showCompactSettingsButton)

                VStack(spacing: 10) {
                    if let toastExpiry {
                        CalmToastView(expiresAt: toastExpiry)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }

                    if layout == .ipad && !typeSize.isAccessibilitySize {
                        shortcutHints(.ipadCapsule)
                    }
                }
                .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.82), value: toastExpiry != nil)
            }

            if layout == .mac {
                shortcutHints(.macFooter)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func shortcutHints(_ style: ShortcutsHintBar.Style) -> some View {
        ShortcutsHintBar(style: style, onSearch: { isSearchFocused = true }, onAdd: onAdd,
                         onCopy: { _ = copySelectedOrSingle() }, onInspect: toggleInspector, onSettings: onOpenSettings,
                         copyEnabled: !isSearchFocused && (selectedID != nil || visibleCodes.count == 1))
    }

    private func toggleInspector() {
        if selectedID == nil { selectedID = visibleCodes.first?.id }
        showInspector.toggle()
    }

    private func workspaceToolbar(showCompactSettingsButton: Bool, countdown: CodesListModel.Countdown, stacked: Bool) -> some View {
        let bar = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        return bar {
            Text(workspaceTitle)
                .font(CalmTypography.pageTitle)
                .foregroundStyle(CalmColor.ink)
                .lineLimit(stacked ? 2 : 1)
                .minimumScaleFactor(0.85)
                .layoutPriority(1)

            if !stacked { Spacer(minLength: 8) }

            CalmGlassContainer(spacing: 8) {
                HStack(spacing: 8) {
                    if case .shared(let period) = countdown {
                        LiveCyclePill(period: period, size: .header, paused: !app.codes.isActive)
                    }

                    if !stacked { toolbarSearchField }

                    Button(action: onAdd) {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .semibold))
                    }
                    .buttonStyle(.calmCircleGlass(size: 38))
                    .accessibilityIdentifier(AccessibilityID.listAdd)
                    .accessibilityLabel(String(localized: "Add Account"))

                    Button(action: toggleInspector) {
                        Image(systemName: "sidebar.right")
                            .font(.system(size: 16, weight: .medium))
                    }
                    .buttonStyle(.calmCircleGlass(size: 38))
                    .accessibilityIdentifier(AccessibilityID.toggleInspector)
                    .accessibilityLabel(String(localized: "Inspector"))

                    if typeSize.isAccessibilitySize && layout == .ipad {
                        shortcutHints(.ipadCapsule)
                    }

                    if showCompactSettingsButton {
                        Button(action: onOpenSettings) {
                            Image(systemName: "gearshape")
                                .font(.system(size: 16, weight: .medium))
                        }
                        .buttonStyle(.calmCircleGlass(size: 38))
                        .accessibilityIdentifier(AccessibilityID.listPreferences)
                        .accessibilityLabel(String(localized: "Settings"))
                    }
                }
            }
            if stacked { toolbarSearchField }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var toolbarSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(CalmColor.secondary)
                .accessibilityHidden(true)

            TextField(String(localized: "Search"), text: queryBinding)
                .font(.subheadline)
                .foregroundStyle(CalmColor.ink)
                .focused($isSearchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier(AccessibilityID.dockSearch)
                .accessibilityAddTraits(.isSearchField)

            if !app.codes.query.isEmpty {
                Button {
                    app.codes.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(CalmColor.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear search"))
            } else if !typeSize.isAccessibilitySize {
                Text("⌘F")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(CalmColor.secondary.opacity(0.8))
            }
        }
        .padding(.horizontal, 12)
        .frame(minWidth: 130, idealWidth: layout == .ipad ? 220 : 200, maxWidth: typeSize.isAccessibilitySize ? .infinity : (layout == .ipad ? 220 : 200))
        .padding(.vertical, 4)
        .frame(minHeight: 38)
        .calmGlassCapsule(interactive: true)
    }

    private func gridScrollView(_ list: CodesListModel.Presentation, sidebarHidden: Bool) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                if app.settings?.backupReminder == true || app.codes.undecryptableCount > 0 {
                    VaultBannersView(
                        showBackupReminder: app.settings?.backupReminder == true,
                        undecryptableCount: app.codes.undecryptableCount,
                        onDismissBackup: { app.settings?.dismissBackupReminder() },
                        onOpenBackup: onOpenSettings
                    )
                }

                if list.state == .filtered || (sidebarHidden && app.codes.hasFilters) {
                    VaultFilterReset(noMatches: list.state == .filtered)
                        .padding(.top, list.state == .filtered ? 36 : 0)
                }
                if list.state == .empty {
                    emptyVaultView
                } else if list.state == .populated {
                    LazyVGrid(columns: typeSize.isAccessibilitySize ? [GridItem(.flexible())] : layout.gridColumns, spacing: layout == .ipad ? 12 : 10) {
                        ForEach(list.rows) { code in
                            cardView(for: code, individual: list.countdown == .individual)
                                .contextMenu { cardContextMenu(code) }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, layout == .ipad ? 72 : 24)
                }
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private func cardView(for code: AccountCurrentCode, individual: Bool) -> some View {
        switch layout {
        case .ipad:
            IPadCodeCardView(
                code: code,
                isSelected: selectedID == code.id,
                isCopied: copiedID == code.id,
                individualCountdown: individual,
                paused: !app.codes.isActive,
                onSelectAndCopy: { selectAndCopy(code) },
                onInspect: { inspect(code) },
                onAdvanceHOTP: { onAdvanceHOTP(code.id) }
            )
        case .mac:
            MacCodeCardView(
                code: code,
                isSelected: selectedID == code.id,
                isCopied: copiedID == code.id,
                individualCountdown: individual,
                paused: !app.codes.isActive,
                onSelectAndCopy: { selectAndCopy(code) },
                onInspect: { inspect(code) },
                onAdvanceHOTP: { onAdvanceHOTP(code.id) }
            )
        }
    }

    @ViewBuilder
    private func cardContextMenu(_ code: AccountCurrentCode) -> some View {
        if code.currentCode != nil {
            Button("Copy", systemImage: "doc.on.doc") { selectAndCopy(code) }
                .accessibilityIdentifier(AccessibilityID.menuCopy)
        }
        if code.type == .HOTP {
            Button("Next code", systemImage: "arrow.clockwise") { onAdvanceHOTP(code.id) }
                .accessibilityIdentifier(AccessibilityID.menuNext)
        }
        Button("Details", systemImage: "info.circle") { inspect(code) }
            .accessibilityIdentifier(AccessibilityID.menuDetails)
        Button(
            code.isFavorite ? "Unfavorite" : "Favorite",
            systemImage: code.isFavorite ? "star.slash" : "star"
        ) {
            onToggleFavorite(code)
        }
        .accessibilityIdentifier(AccessibilityID.menuFavorite)
        Button("Edit", systemImage: "square.and.pencil") { onEdit(code) }
            .accessibilityIdentifier(AccessibilityID.menuEdit)
        Button("Delete", systemImage: "trash", role: .destructive) { onRequestDelete(code) }
            .accessibilityIdentifier(AccessibilityID.menuDelete)
    }

    private var emptyVaultView: some View {
        VStack(spacing: 16) {
            Spacer()
            CalmCard(
                cornerRadius: CalmLayout.heroCardCornerRadius,
                contentPadding: EdgeInsets(top: 32, leading: 28, bottom: 28, trailing: 28)
            ) {
                VStack(spacing: 14) {
                    VaultMarkView(size: 56)
                    Text("No accounts yet")
                        .font(CalmTypography.cardTitle)
                        .foregroundStyle(CalmColor.ink)
                    Text("Add your accounts using the button below")
                        .font(.subheadline)
                        .foregroundStyle(CalmColor.secondary)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier(AccessibilityID.listEmpty)
                    Button(action: onAdd) {
                        Label("Add Account", systemImage: "plus")
                    }
                    .buttonStyle(.calmPrimary(height: 46))
                    .frame(maxWidth: 240)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: 420)
            Spacer()
        }
        .padding(24)
    }

    @ViewBuilder
    private var inspectorContent: some View {
        if let id = selectedID, app.codes.codes.contains(where: { $0.id == id }) {
            NavigationStack {
                AccountDetailView(accountID: id, embeddedInInspector: true)
            }
        } else {
            ContentUnavailableView(
                "Select an account",
                systemImage: "sidebar.right",
                description: Text("Choose a card to inspect its details and secret key.")
            )
        }
    }

    private func selectAndCopy(_ code: AccountCurrentCode) {
        selectedID = code.id
        guard let expiry = onCopy(code) else { return }
        copiedID = code.id
        toastExpiry = expiry

        copiedClearTask?.cancel()
        copiedClearTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            if copiedID == code.id { copiedID = nil }
        }

        toastClearTask?.cancel()
        toastClearTask = Task { @MainActor in
            let delay = min(2.4, max(1.2, expiry.timeIntervalSinceNow))
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            if toastExpiry == expiry { toastExpiry = nil }
        }
    }

    private func inspect(_ code: AccountCurrentCode) {
        selectedID = code.id
        showInspector = true
    }

    private func copySelectedOrSingle() -> Bool {
        let target = selectedID.flatMap { id in visibleCodes.first { $0.id == id } }
            ?? (visibleCodes.count == 1 ? visibleCodes.first : nil)
        guard let target else { return false }
        selectAndCopy(target)
        return true
    }
}
