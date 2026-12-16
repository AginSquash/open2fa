import SwiftUI

/// Bottom keyboard shortcut bar (`Col 18` glass capsule on iPad, calm footer row on Mac Catalyst).
struct ShortcutsHintBar: View {
    enum Style {
        case ipadCapsule
        case macFooter
    }

    let style: Style
    let onSearch: () -> Void
    let onAdd: () -> Void
    let onCopy: () -> Void
    let onInspect: () -> Void
    let onSettings: () -> Void
    let copyEnabled: Bool

    private var hints: [(key: String, label: String)] {
        [
            ("⌘F", L10n.Common.search),
            ("⌘N", L10n.Common.add),
            ("⌘C", L10n.Common.copy),
            ("⌘I", L10n.Workspace.inspector),
            (VaultSettingsShortcut.label, L10n.Settings.title)
        ]
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            fullBar.fixedSize(horizontal: true, vertical: false)
            Menu {
                Button(action: onSearch) { Text(L10n.Common.search) + Text(verbatim: "  ⌘F") }
                Button(action: onAdd) { Text(L10n.Common.add) + Text(verbatim: "  ⌘N") }
                Button(action: onCopy) { Text(L10n.Common.copy) + Text(verbatim: "  ⌘C") }
                    .disabled(!copyEnabled)
                Button(action: onInspect) { Text(L10n.Workspace.inspector) + Text(verbatim: "  ⌘I") }
                Button(action: onSettings) { Text(L10n.Settings.title) + Text(verbatim: "  " + VaultSettingsShortcut.label) }
            } label: {
                Label(L10n.Workspace.shortcuts, systemImage: "keyboard")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 20))
                    .frame(width: 48, height: 44)
                    .calmGlassCapsule()
            }
            .padding(.bottom, style == .macFooter ? 8 : 0)
        }
    }

    @ViewBuilder
    private var fullBar: some View {
        switch style {
        case .ipadCapsule:
            HStack(spacing: 14) {
                hintItems
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 36)
            .calmGlassCapsule()
            .padding(.bottom, 12)
        case .macFooter:
            HStack(spacing: 16) {
                hintItems
                Spacer()
            }
            .padding(.horizontal, 20)
            .frame(minHeight: 32)
            .background(CalmColor.canvas)
            .overlay(alignment: .top) {
                CalmDivider(leadingInset: 0, trailingInset: 0)
            }
        }
    }

    private var hintItems: some View {
        ForEach(Array(hints.enumerated()), id: \.offset) { index, item in
            HStack(spacing: 5) {
                Text(item.key)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(CalmColor.ink)
                Text(item.label)
                    .font(.caption)
                    .foregroundStyle(CalmColor.secondary)
            }
            if index < hints.count - 1 {
                Text(verbatim: "·")
                    .font(.caption)
                    .foregroundStyle(CalmColor.secondary.opacity(0.6))
            }
        }
    }
}
