import SwiftUI

private extension AccountCurrentCode {
    // UIKit holds the swiped cell in a separate view until the gesture closes.
    // Moving that cell leaves its destination empty. Insert a fresh cell only
    // for the account crossing the boundary between favorites and other rows.
    var listRowID: String { (isFavorite ? "favorite:" : "account:") + id }
}

/// Main iPhone Calm Vault codes list (`Col 1 · Codes Light` and `Col 2 · Codes Dark`).
struct CodesListView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.calmReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @Binding var path: [ContentView.Route]
    @FocusState.Binding var isSearchFocused: Bool
    let sheetPresented: Bool
    let banners: VaultBannersView?
    let onAdd: () -> Void
    let onCopy: (AccountCurrentCode) -> Date?
    let onAdvanceHOTP: (String) -> Void
    let onToggleFavorite: (AccountCurrentCode) -> Void
    let onRequestDelete: (AccountCurrentCode) -> Void
    let onMove: (IndexSet, Int) -> Void

    @State private var copiedID: String?
    @State private var toastExpiry: Date?
    @State private var copiedClearTask: Task<Void, Never>?
    @State private var toastClearTask: Task<Void, Never>?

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
        GeometryReader { geometry in
            // Count the home indicator inset once. Keep a margin on phones
            // without one, and a smaller gap above the software keyboard.
            let bottom = geometry.safeAreaInsets.bottom
            let gap = max(isSearchFocused ? 8 : 0, CalmLayout.screenHorizontalPadding - bottom)
            let list = app.codes.presentation
            content(list)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    bottomOverlay(list).padding(.bottom, gap)
                }
        }
        .toolbar(.hidden, for: .navigationBar)
        .background {
            // Leave Command-C to the text input while searching. Use the same
            // confirmation and expiry as a tap on the single visible account.
            if !isSearchFocused, path.isEmpty, !sheetPresented {
                let matches = app.codes.visible()
                if matches.count == 1, let code = matches.first {
                    Button(L10n.Codes.copyCode) { handleCopy(code) }
                        .keyboardShortcut("c", modifiers: .command)
                        .hidden()
                }
            }
        }
        .onChange(of: path) { _, routes in
            // Otherwise a pop can restore keyboard focus before the safe-area
            // inset has moved the dock, leaving the search field under the keys.
            if !routes.isEmpty { isSearchFocused = false }
        }
        .onKeyPress(.escape) {
            guard path.isEmpty, !sheetPresented else { return .ignored }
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
    }

    private func content(_ list: CodesListModel.Presentation) -> some View {
        ZStack {
            CalmColor.canvas
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar(list.countdown)
                    .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                if list.state == .empty {
                    emptyVaultState
                } else {
                    mainList(list)
                }
            }
        }
        .onDisappear {
            isSearchFocused = false
            copiedClearTask?.cancel()
            toastClearTask?.cancel()
            copiedClearTask = nil
            toastClearTask = nil
            copiedID = nil
            toastExpiry = nil
        }
    }

    private func headerBar(_ countdown: CodesListModel.Countdown) -> some View {
        HStack(spacing: 0) {
            Text(L10n.Common.appName)
                .font(CalmTypography.screenTitle)
                .lineLimit(1)
                .minimumScaleFactor(0.45)
                .foregroundStyle(CalmColor.ink)

            // Count the gap just once. A three-digit timer still leaves
            // room for the full title on SE at the largest text size.
            Spacer(minLength: 8)

            // Only the gear uses glass. Grouping it with a conditional timer
            // can leave its accessibility frame at the group's old origin.
            if case .shared(let period) = countdown {
                LiveCyclePill(period: period, size: .header, paused: !app.codes.isActive)
                    .padding(.trailing, 8)
            }

            Button {
                path.append(.preferences)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 18, weight: .medium))
            }
            .buttonStyle(.calmCircleGlass(size: CalmLayout.headerButtonSize))
            .accessibilityIdentifier(AccessibilityID.listPreferences)
            .accessibilityLabel(L10n.Settings.title)
        }
    }

    private func mainList(_ list: CodesListModel.Presentation) -> some View {
        let codes = list.rows
        let compactSearch = typeSize.isAccessibilitySize && isSearchFocused && !app.codes.query.isEmpty
        return List {
            if !app.codes.availableTags.isEmpty {
                FilterPillsBar(tags: app.codes.availableTags, selectedTag: selectedTagBinding)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            if let banners {
                banners
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            if list.state == .filtered || app.codes.showFavoritesOnly {
                // SwiftUI includes the bottom inset in the empty message's
                // accessibility frame. Nothing follows it in a filtered list.
                let bottom: CGFloat = compactSearch && list.state == .filtered ? 0 : 24
                VaultFilterReset(noMatches: list.state == .filtered, compactSearch: compactSearch)
                    .listRowInsets(EdgeInsets(top: compactSearch ? 0 : 24, leading: 16, bottom: bottom, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            if list.state == .populated {
                ForEach(codes, id: \.listRowID) { code in
                    rowCell(code: code, individual: list.countdown == .individual,
                            isFirst: code.id == codes.first?.id, isLast: code.id == codes.last?.id)
                }
                .onMove { indices, destination in
                    guard !app.codes.hasFilters else { return }
                    onMove(indices, destination)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, 16, for: .scrollContent)
        .environment(\.defaultMinListRowHeight, 1)
        // Fade the scrolling rows under the floating controls, never the controls themselves.
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .black.opacity(0.35), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: CalmLayout.dockHeight + CalmLayout.screenHorizontalPadding + 8)
            }
            .ignoresSafeArea(.container, edges: .bottom)
        }
    }

    private func rowCell(code: AccountCurrentCode, individual: Bool, isFirst: Bool, isLast: Bool) -> some View {
        let topRadius: CGFloat = isFirst ? CalmLayout.cardCornerRadius : 0
        let bottomRadius: CGFloat = isLast ? CalmLayout.cardCornerRadius : 0
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: topRadius,
            bottomLeadingRadius: bottomRadius,
            bottomTrailingRadius: bottomRadius,
            topTrailingRadius: topRadius,
            style: .continuous
        )

        return AccountRowView(
            code: code,
            isCopied: copiedID == code.id,
            paused: !app.codes.isActive,
            individualCountdown: individual,
            onCopy: handleCopy,
            onAdvanceHOTP: onAdvanceHOTP,
            onOpenDetails: { path.append(.detail(id: $0.id)) },
            onToggleFavorite: toggleFavorite,
            onEdit: { path.append(.edit(id: $0.id)) },
            onDelete: onRequestDelete
        )
        .overlay(alignment: .bottom) {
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
            top: 0,
            leading: CalmLayout.screenHorizontalPadding,
            bottom: 0,
            trailing: CalmLayout.screenHorizontalPadding
        ))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .contextMenu {
            rowContextMenu(code)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                toggleFavorite(code)
            } label: {
                Image(systemName: code.isFavorite ? "star.slash" : "star.fill")
            }
            .accessibilityLabel(code.isFavorite ? Text(L10n.Codes.unfavorite) : Text(L10n.Codes.favorite))
            .tint(CalmColor.accent)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                onRequestDelete(code)
            } label: {
                Image(systemName: "trash")
            }
            .accessibilityLabel(Text(L10n.Common.delete))
            .tint(.red)

            Button {
                path.append(.detail(id: code.id))
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .accessibilityLabel(Text(L10n.Codes.details))
            .tint(CalmColor.secondary)
        }
    }

    private func toggleFavorite(_ code: AccountCurrentCode) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.24)) {
            onToggleFavorite(code)
        }
    }

    @ViewBuilder
    private func rowContextMenu(_ code: AccountCurrentCode) -> some View {
        if code.currentCode != nil {
            Button(L10n.Common.copy, systemImage: "doc.on.doc") { handleCopy(code) }
                .accessibilityIdentifier(AccessibilityID.menuCopy)
        }
        if code.type == .HOTP {
            Button(L10n.Codes.next, systemImage: "arrow.clockwise") { onAdvanceHOTP(code.id) }
                .accessibilityIdentifier(AccessibilityID.menuNext)
        }
        Button(L10n.Codes.details, systemImage: "info.circle") { path.append(.detail(id: code.id)) }
            .accessibilityIdentifier(AccessibilityID.menuDetails)

        Button(
            code.isFavorite ? L10n.Codes.unfavorite : L10n.Codes.favorite,
            systemImage: code.isFavorite ? "star.slash" : "star"
        ) {
            toggleFavorite(code)
        }
        .accessibilityIdentifier(AccessibilityID.menuFavorite)

        Button(L10n.Common.edit, systemImage: "square.and.pencil") { path.append(.edit(id: code.id)) }
            .accessibilityIdentifier(AccessibilityID.menuEdit)

        Button(L10n.Common.delete, systemImage: "trash", role: .destructive) { onRequestDelete(code) }
            .accessibilityIdentifier(AccessibilityID.menuDelete)
    }

    private var emptyVaultState: some View {
        let compact = typeSize.isAccessibilitySize
        let insets = compact
            ? EdgeInsets(top: 12, leading: 14, bottom: 14, trailing: 14)
            : EdgeInsets(top: 32, leading: 24, bottom: 28, trailing: 24)
        return ScrollView {
            VStack(spacing: CalmLayout.sectionSpacing) {
                banners

                CalmCard(cornerRadius: CalmLayout.heroCardCornerRadius, contentPadding: insets) {
                    VStack(spacing: 14) {
                        if !compact { VaultMarkView(size: 56) }

                        Text(L10n.Codes.empty)
                            .font(CalmTypography.cardTitle)
                            .foregroundStyle(CalmColor.ink)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier(AccessibilityID.listEmpty)

                        // At larger sizes keep the action immediately below the heading.
                        if !compact {
                            Text(L10n.Codes.addBelow)
                                .font(.subheadline)
                                .foregroundStyle(CalmColor.secondary)
                                .multilineTextAlignment(.center)
                        }

                        Button(action: onAdd) {
                            ViewThatFits(in: .horizontal) {
                                Label(L10n.Account.add, systemImage: "plus").fixedSize()
                                Text(L10n.Account.add)
                            }
                        }
                        .buttonStyle(.calmPrimary(height: 46))
                        .accessibilityIdentifier(AccessibilityID.listEmptyAdd)
                        .padding(.top, compact ? 0 : 6)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                .padding(.top, compact ? 0 : 24)
            }
        }
    }

    private func bottomOverlay(_ list: CodesListModel.Presentation) -> some View {
        VStack(spacing: 10) {
            if list.state == .populated || toastExpiry != nil {
                CalmToastView(expiresAt: toastExpiry)
            }

            BottomGlassDock(
                query: queryBinding,
                isSearchFocused: $isSearchFocused,
                onAdd: onAdd
            )
        }
    }

    private func handleCopy(_ code: AccountCurrentCode) {
        guard let expiry = onCopy(code) else { return }
        // A multiline confirmation and the keyboard can fill the entire
        // results area. Keep the query, and make room after a successful copy.
        if typeSize.isAccessibilitySize && isSearchFocused { isSearchFocused = false }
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
