import SwiftUI

/// Main iPhone Calm Vault codes list (`Col 1 · Codes Light` and `Col 2 · Codes Dark`).
struct CodesListView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Binding var path: [ContentView.Route]
    let onCopy: (AccountCurrentCode) -> Date?
    let onAdvanceHOTP: (String) -> Void
    let onToggleFavorite: (AccountCurrentCode) -> Void
    let onRequestDelete: (AccountCurrentCode) -> Void
    let onMove: (IndexSet, Int) -> Void

    @FocusState private var isSearchFocused: Bool
    @State private var copiedID: String?
    @State private var toastExpiry: Date?
    @State private var copiedClearTask: Task<Void, Never>?
    @State private var toastClearTask: Task<Void, Never>?

    private var visibleCodes: [AccountCurrentCode] {
        app.codes.visible()
    }

    private var hasTimedAccounts: Bool {
        app.codes.codes.contains { $0.type == .TOTP || $0.steam }
    }

    private var canReorder: Bool {
        app.codes.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && app.codes.selectedTag == nil
            && !app.codes.showFavoritesOnly
    }

    private var queryBinding: Binding<String> {
        Binding(
            get: { app.codes.query },
            set: { app.codes.query = $0 }
        )
    }

    private var selectedTagBinding: Binding<String?> {
        Binding(
            get: { app.codes.selectedTag },
            set: { app.codes.selectedTag = $0 }
        )
    }

    var body: some View {
        ZStack {
            CalmColor.canvas
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                    .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                if app.codes.codes.isEmpty {
                    emptyVaultState
                } else {
                    mainList
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomOverlay
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearchRequested)) { _ in
            isSearchFocused = true
        }
        .onKeyPress(.escape) {
            if !app.codes.query.isEmpty {
                app.codes.query = ""
                return .handled
            }
            if isSearchFocused {
                isSearchFocused = false
                return .handled
            }
            return .ignored
        }
        .onDisappear {
            copiedClearTask?.cancel()
            toastClearTask?.cancel()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Text("Open2FA")
                .font(CalmTypography.screenTitle)
                .foregroundStyle(CalmColor.ink)

            Spacer()

            CalmGlassContainer(spacing: 8) {
                HStack(spacing: 8) {
                    if hasTimedAccounts {
                        LiveCyclePill(period: 30, size: .header, paused: !app.codes.isActive)
                    }

                    Button {
                        path.append(.preferences)
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 18, weight: .medium))
                    }
                    .buttonStyle(.calmCircleGlass(size: CalmLayout.headerButtonSize))
                    .accessibilityIdentifier(AccessibilityID.listPreferences)
                    .accessibilityLabel(String(localized: "Settings"))
                }
            }
        }
    }

    private var mainList: some View {
        let codes = visibleCodes
        return List {
            if !app.codes.availableTags.isEmpty {
                FilterPillsBar(tags: app.codes.availableTags, selectedTag: selectedTagBinding)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            if app.settings?.backupReminder == true || app.codes.undecryptableCount > 0 {
                VaultBannersView(
                    showBackupReminder: app.settings?.backupReminder == true,
                    undecryptableCount: app.codes.undecryptableCount,
                    onDismissBackup: { app.settings?.dismissBackupReminder() },
                    onOpenBackup: { path.append(.preferences) }
                )
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if codes.isEmpty {
                emptySearchState
                    .listRowInsets(EdgeInsets(top: 24, leading: 16, bottom: 24, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                ForEach(Array(codes.enumerated()), id: \.element.id) { index, code in
                    let isFirst = index == 0
                    let isLast = index == codes.count - 1
                    rowCell(code: code, isFirst: isFirst, isLast: isLast)
                }
                .onMove { indices, destination in
                    guard canReorder else { return }
                    onMove(indices, destination)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1)
    }

    private func rowCell(code: AccountCurrentCode, isFirst: Bool, isLast: Bool) -> some View {
        let topRadius: CGFloat = isFirst ? CalmLayout.cardCornerRadius : 0
        let bottomRadius: CGFloat = isLast ? CalmLayout.cardCornerRadius : 0
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: topRadius,
            bottomLeadingRadius: bottomRadius,
            bottomTrailingRadius: bottomRadius,
            topTrailingRadius: topRadius,
            style: .continuous
        )

        return VStack(spacing: 0) {
            AccountRowView(
                code: code,
                isCopied: copiedID == code.id,
                paused: !app.codes.isActive,
                onCopy: handleCopy,
                onAdvanceHOTP: onAdvanceHOTP,
                onOpenDetails: { path.append(.detail(id: $0.id)) },
                onToggleFavorite: onToggleFavorite,
                onEdit: { path.append(.edit(id: $0.id)) },
                onDelete: onRequestDelete
            )

            if !isLast {
                CalmDivider(
                    leadingInset: CalmLayout.rowDividerLeadingInset,
                    trailingInset: CalmLayout.rowDividerTrailingInset
                )
            }
        }
        .background(CalmColor.surface, in: shape)
        .overlay(
            shape.strokeBorder(CalmColor.surfaceBorder, lineWidth: 1)
                .padding(.top, isFirst ? 0 : -1)
                .padding(.bottom, isLast ? 0 : -1)
        )
        .clipShape(shape)
        .listRowInsets(EdgeInsets(
            top: isFirst ? 2 : 0,
            leading: CalmLayout.screenHorizontalPadding,
            bottom: isLast ? 16 : 0,
            trailing: CalmLayout.screenHorizontalPadding
        ))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .contextMenu {
            rowContextMenu(code)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                onToggleFavorite(code)
            } label: {
                Label(
                    code.isFavorite ? "Unfavorite" : "Favorite",
                    systemImage: code.isFavorite ? "star.slash" : "star.fill"
                )
            }
            .tint(CalmColor.accent)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                onRequestDelete(code)
            } label: {
                Label("Delete", systemImage: "trash")
            }

            Button {
                path.append(.detail(id: code.id))
            } label: {
                Label("Details", systemImage: "slider.horizontal.3")
            }
            .tint(CalmColor.secondary)
        }
    }

    @ViewBuilder
    private func rowContextMenu(_ code: AccountCurrentCode) -> some View {
        if code.currentCode != nil {
            Button("Copy", systemImage: "doc.on.doc") { handleCopy(code) }
                .accessibilityIdentifier(AccessibilityID.menuCopy)
        }
        if code.type == .HOTP {
            Button("Next code", systemImage: "arrow.clockwise") { onAdvanceHOTP(code.id) }
                .accessibilityIdentifier(AccessibilityID.menuNext)
        }
        Button("Details", systemImage: "info.circle") { path.append(.detail(id: code.id)) }
            .accessibilityIdentifier(AccessibilityID.menuDetails)

        Button(
            code.isFavorite ? "Unfavorite" : "Favorite",
            systemImage: code.isFavorite ? "star.slash" : "star"
        ) {
            onToggleFavorite(code)
        }
        .accessibilityIdentifier(AccessibilityID.menuFavorite)

        Button("Edit", systemImage: "square.and.pencil") { path.append(.edit(id: code.id)) }
            .accessibilityIdentifier(AccessibilityID.menuEdit)

        Button("Delete", systemImage: "trash", role: .destructive) { onRequestDelete(code) }
            .accessibilityIdentifier(AccessibilityID.menuDelete)
    }

    private var emptyVaultState: some View {
        ScrollView {
            VStack(spacing: CalmLayout.sectionSpacing) {
                if app.settings?.backupReminder == true || app.codes.undecryptableCount > 0 {
                    VaultBannersView(
                        showBackupReminder: app.settings?.backupReminder == true,
                        undecryptableCount: app.codes.undecryptableCount,
                        onDismissBackup: { app.settings?.dismissBackupReminder() },
                        onOpenBackup: { path.append(.preferences) }
                    )
                }

                CalmCard(
                    cornerRadius: CalmLayout.heroCardCornerRadius,
                    contentPadding: EdgeInsets(top: 32, leading: 24, bottom: 28, trailing: 24)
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

                        Button {
                            path.append(.add)
                        } label: {
                            Label("Add Account", systemImage: "plus")
                        }
                        .buttonStyle(.calmPrimary(height: 46))
                        .padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                .padding(.top, 24)
            }
        }
    }

    private var emptySearchState: some View {
        ContentUnavailableView.search(text: app.codes.query.isEmpty ? (app.codes.selectedTag ?? "") : app.codes.query)
    }

    private var bottomOverlay: some View {
        ZStack(alignment: .bottom) {
            CalmScrollEdgeFade(height: toastExpiry != nil ? 136 : 92)

            VStack(spacing: 10) {
                if let toastExpiry {
                    CalmToastView(expiresAt: toastExpiry)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }

                BottomGlassDock(
                    query: queryBinding,
                    isSearchFocused: $isSearchFocused,
                    onAdd: { path.append(.add) }
                )
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.82), value: toastExpiry != nil)
        }
    }

    private func handleCopy(_ code: AccountCurrentCode) {
        guard let expiry = onCopy(code) else { return }
        copiedID = code.id
        toastExpiry = expiry

        copiedClearTask?.cancel()
        copiedClearTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            if copiedID == code.id {
                copiedID = nil
            }
        }

        toastClearTask?.cancel()
        toastClearTask = Task { @MainActor in
            let delay = min(2.4, max(1.2, expiry.timeIntervalSinceNow))
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            if toastExpiry == expiry {
                toastExpiry = nil
            }
        }
    }
}
