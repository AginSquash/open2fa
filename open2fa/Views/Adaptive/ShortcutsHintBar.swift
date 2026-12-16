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

    private var hints: [(key: String, label: LocalizedStringKey)] {
        [
            ("⌘F", "Search"),
            ("⌘N", "Add"),
            ("⌘C", "Copy"),
            ("⌘I", "Inspector"),
            (VaultSettingsShortcut.label, "Settings")
        ]
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            fullBar.fixedSize(horizontal: true, vertical: false)
            Menu {
                Button(action: onSearch) { Text("Search") + Text(verbatim: "  ⌘F") }
                Button(action: onAdd) { Text("Add") + Text(verbatim: "  ⌘N") }
                Button(action: onCopy) { Text("Copy") + Text(verbatim: "  ⌘C") }
                    .disabled(!copyEnabled)
                Button(action: onInspect) { Text("Inspector") + Text(verbatim: "  ⌘I") }
                Button(action: onSettings) { Text("Settings") + Text(verbatim: "  " + VaultSettingsShortcut.label) }
            } label: {
                Label("Keyboard shortcuts", systemImage: "keyboard")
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
                Text("·")
                    .font(.caption)
                    .foregroundStyle(CalmColor.secondary.opacity(0.6))
            }
        }
    }
}
