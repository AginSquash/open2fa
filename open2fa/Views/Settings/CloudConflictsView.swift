import SwiftUI

struct CloudConflictLabel: View {
    let count: Int

    var body: some View {
        Label(String(format: String(localized: "Review iCloud conflicts (%d)"), count),
              systemImage: "icloud.and.arrow.up")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(CalmColor.ink)
    }
}

struct CloudConflictsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppModel.self) private var app
    let settings: SettingsModel
    @State private var comparisons: [CloudConflict] = []
    @State private var error: String?
    @State private var decision: Decision?
    @State private var busy = false
    @State private var recheckedID: String?
    @State private var expandedID: String?
    @State private var copiedID: String?

    private struct Decision: Identifiable {
        let item: CloudConflict
        let choice: CloudConflict.Choice
        var id: String { item.id }
        var deletes: Bool { choice == .local ? item.localLabel == nil : item.remoteLabel == nil }
    }

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(CalmColor.expiring) }
            if app.codes.isActive {
                if comparisons.isEmpty && error == nil { Text("Nothing to review") }
                ForEach(comparisons.filter { $0.canChoose && !$0.isPostponed }) { item in
                    Section {
                        comparison("On this device", item.localLabel ?? String(localized: "Deleted"))
                        comparison("iCloud", item.remoteLabel ?? String(localized: "Deleted"))
                        if item.involvesDeletion { Text("One copy was deleted.") }
                        else if item.differentSecrets { Text("The secrets differ.") }
                        else { Text("Account details or counters differ.") }
                        Text("Keep sends this version to your other devices. Using iCloud replaces this device’s copy.")
                            .font(.footnote).foregroundStyle(CalmColor.secondary)
                        Button("Keep on this device") { choose(item, .local) }
                        Button("Use iCloud copy") { choose(item, .remote) }
                    }
                }
                ForEach(CloudConflict.Issue.allCases, id: \.self) { issue in
                    let items = comparisons.filter { $0.issue == issue && !$0.isPostponed }.sorted { $0.reference < $1.reference }
                    if !items.isEmpty {
                        Section {
                            ForEach(items) { item in pausedRow(item) }
                        } header: {
                            Text(issue.title).textCase(nil).foregroundStyle(CalmColor.secondary)
                        } footer: {
                            Text("Sync is paused. Tap a record to identify it and see recovery options.")
                                .foregroundStyle(CalmColor.secondary)
                        }
                    }
                }
                let postponed = comparisons.filter(\.isPostponed)
                if !postponed.isEmpty {
                    Section {
                        ForEach(postponed) { item in pausedRow(item) }
                    } header: {
                        Text("Postponed iCloud conflicts").textCase(nil).foregroundStyle(CalmColor.secondary)
                    } footer: {
                        Text("These records stay in iCloud. Sync is paused until you resolve them. New versions return to review.")
                            .foregroundStyle(CalmColor.secondary)
                    }
                }
            }
        }
        .tint(CalmColor.ink)
        .disabled(busy)
        .navigationTitle("iCloud conflicts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Decide later") { dismiss() }
            }
        }
        .alert(item: $decision) { action in
            if action.choice == .repairFromDevice {
                return Alert(title: Text("Replace the iCloud copy?"),
                    message: Text("The verified copy on this device will replace the unreadable copy in iCloud and sync to your other devices. Any changes in the unreadable copy will be lost."),
                    primaryButton: .destructive(Text("Replace iCloud copy")) { apply(action) }, secondaryButton: .cancel())
            }
            if action.choice == .repairFromCloud {
                return Alert(title: Text("Restore from iCloud?"),
                    message: Text("The verified iCloud copy will be saved on this device. Any changes in an unreadable local copy will be lost."),
                    primaryButton: .destructive(Text("Restore from iCloud")) { apply(action) }, secondaryButton: .cancel())
            }
            return Alert(title: action.deletes ? Text("Delete on all devices?") : Text("Restore on all devices?"),
                         primaryButton: .destructive(Text("Apply decision")) { apply(action) },
                         secondaryButton: .cancel())
        }
        .onChange(of: settings.conflictVersion, initial: true) { _, _ in reload() }
        .onChange(of: app.codes.isActive) { _, active in
            if !active { comparisons = []; decision = nil; dismiss() }
        }
        .onDisappear { comparisons = []; decision = nil }
    }

    private func comparison(_ title: LocalizedStringKey, _ value: String) -> some View {
        LabeledContent(title) { Text(value).foregroundStyle(CalmColor.secondary) }
    }

    private func recoveryAction(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.medium))
                .underline()
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: CalmLayout.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }

    private func pausedRow(_ item: CloudConflict) -> some View {
        let reference = String(format: String(localized: "Record #%lld"), item.reference)
        let label = item.localLabel ?? item.remoteLabel
        let expanded = expandedID == item.id
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 12) {
            layout {
                Button {
                    expandedID = expanded ? nil : item.id
                    copiedID = nil
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.forward")
                            .font(.caption.weight(.semibold)).foregroundStyle(CalmColor.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            if let label { Text(label) }
                            Text(reference)
                                .font(label == nil ? .body : .footnote)
                                .foregroundStyle(label == nil ? CalmColor.ink : CalmColor.secondary)
                            if let date = item.remoteDate {
                                Text(date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(CalmColor.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.conflictDetailsPrefix + String(item.reference))
                if item.isPostponed {
                    recoveryAction("Review now") { postpone(item, false) }
                } else {
                    recoveryAction("Check again") { choose(item, .retry) }
                        .accessibilityHint(Text(label ?? reference))
                }
            }
            if recheckedID == item.id {
                Text("Checked again. Sync is still paused.")
                    .font(.footnote).foregroundStyle(CalmColor.secondary)
            }
            if expanded {
                recoveryDetails(item)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func recoveryDetails(_ item: CloudConflict) -> some View {
        Divider()
        VStack(alignment: .leading, spacing: 8) {
            if let previous = item.previousLabel {
                comparison("Last verified name", previous)
            }
            comparison("On this device", item.localLabel ?? localStatus(item))
            if let date = item.localDate {
                comparison("Last change on this device", date.formatted(date: .abbreviated, time: .shortened))
            }
            comparison("iCloud", item.remoteLabel ?? (item.remoteDeleted ? String(localized: "Deleted") : String(localized: "Unverified")))
            comparison("Saved iCloud versions", String(item.versionCount))
            Button {
                SensitivePasteboard.copy(item.id, lifetime: 60)
                copiedID = item.id
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.on.doc")
                        Text(copiedID == item.id ? String(localized: "Copied") : String(localized: "Shortcuts ID"))
                    }
                    Text(item.id).font(.caption.monospaced()).foregroundStyle(.primary)
                }
                .frame(minHeight: CalmLayout.minTapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier(AccessibilityID.conflictShortcutsID)
            Text("Compare this ID with Shortcuts ID in account details on a device where the code works.")
                .foregroundStyle(CalmColor.secondary)
        }
        .font(.footnote)
        if !item.isPostponed, item.issue != .pending {
            if let choice = item.repair {
                Button(choice == .repairFromDevice ? String(localized: "Replace iCloud copy") : String(localized: "Restore from iCloud")) {
                    choose(item, choice)
                }
                .buttonStyle(.calmPrimary(height: CalmLayout.minTapTarget))
            } else {
                Text("If another device can read this account, export an encrypted backup there and import it here. Then check again.")
                    .font(.footnote).foregroundStyle(CalmColor.secondary)
            }
            recoveryAction("Postpone on this device") { postpone(item, true) }
            Text("Keeps both copies unchanged. You can reopen this record in Settings.")
                .font(.footnote).foregroundStyle(CalmColor.secondary)
        }
    }

    private func localStatus(_ item: CloudConflict) -> String {
        if !item.hasLocalCopy { return String(localized: "No copy on this device") }
        return item.localDeleted ? String(localized: "Deleted") : String(localized: "Unverified")
    }

    private func postpone(_ item: CloudConflict, _ postponed: Bool) {
        error = nil
        do {
            try settings.setPostponed(postponed, conflict: item)
            expandedID = nil
            recheckedID = nil
        } catch { self.error = error.localizedDescription }
        reload()
    }

    private func reload() {
        guard app.codes.isActive else { comparisons = []; return }
        do { comparisons = try settings.cloudConflicts() }
        catch { comparisons = []; self.error = error.localizedDescription }
    }

    private func choose(_ item: CloudConflict, _ choice: CloudConflict.Choice) {
        let action = Decision(item: item, choice: choice)
        if choice == .repairFromDevice || choice == .repairFromCloud || (item.involvesDeletion && choice != .retry) { decision = action }
        else { apply(action) }
    }

    private func apply(_ action: Decision) {
        guard !busy else { return }
        busy = true
        error = nil
        recheckedID = nil
        Task {
            defer { busy = false }
            do {
                try await settings.resolve(action.item, choice: action.choice)
                if action.choice == .retry {
                    recheckedID = action.item.id
                    expandedID = action.item.id
                }
            } catch AccountEditorError.changed {
                error = String(localized: "Review the latest versions before choosing again.")
            } catch is AccountCloudRecord.InvalidRecord {
                expandedID = action.item.id
                error = String(localized: "The iCloud record is damaged or uses an unsupported format.")
            } catch { self.error = error.localizedDescription }
            reload()
        }
    }
}

private extension CloudConflict.Issue {
    var title: LocalizedStringKey {
        switch self {
        case .cloudCopy: "Couldn’t verify the iCloud copy"
        case .deviceCopy: "Couldn’t verify the copy on this device"
        case .bothCopies: "Couldn’t verify either copy"
        case .malformed: "The iCloud record is damaged or uses an unsupported format."
        case .noDeviceCopy: "No copy on this device"
        case .pending: "Waiting for verification"
        }
    }
}
