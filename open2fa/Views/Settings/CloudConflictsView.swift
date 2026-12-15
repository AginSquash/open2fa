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
                        LabeledContent("On this device", value: item.localLabel ?? String(localized: "Deleted"))
                        LabeledContent("iCloud", value: item.remoteLabel ?? String(localized: "Deleted"))
                        if item.involvesDeletion { Text("One copy was deleted.") }
                        else if item.differentSecrets { Text("The secrets differ.") }
                        else { Text("Account details or counters differ.") }
                        Text("Keep sends this version to your other devices. Using iCloud replaces this device’s copy.")
                            .font(.footnote).foregroundStyle(.secondary)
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
                            Text(issue.title).textCase(nil)
                        } footer: {
                            Text("Sync is paused. Tap a record to identify it and see recovery options.")
                        }
                    }
                }
                let postponed = comparisons.filter(\.isPostponed)
                if !postponed.isEmpty {
                    Section {
                        ForEach(postponed) { item in pausedRow(item) }
                    } header: {
                        Text("Postponed iCloud conflicts").textCase(nil)
                    } footer: {
                        Text("These records stay in iCloud. Sync is paused until you resolve them. New versions return to review.")
                    }
                }
            }
        }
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

    private func pausedRow(_ item: CloudConflict) -> some View {
        let reference = String(format: String(localized: "Record #%lld"), item.reference)
        let label = item.localLabel ?? item.remoteLabel
        let expanded = expandedID == item.id
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    expandedID = expanded ? nil : item.id
                    copiedID = nil
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.forward")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            if let label { Text(label) }
                            Text(reference)
                                .font(label == nil ? .body : .footnote)
                                .foregroundStyle(label == nil ? .primary : .secondary)
                            if let date = item.remoteDate {
                                Text(date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("conflict.details.\(item.reference)")
                if item.isPostponed {
                    Button("Review now") { postpone(item, false) }
                        .buttonStyle(.borderless)
                } else {
                    Button("Check again") { choose(item, .retry) }
                        .buttonStyle(.borderless)
                        .accessibilityHint(Text(label ?? reference))
                }
            }
            if recheckedID == item.id {
                Text("Checked again. Sync is still paused.")
                    .font(.footnote).foregroundStyle(.secondary)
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
                LabeledContent("Last verified name", value: previous)
            }
            LabeledContent("On this device", value: item.localLabel ?? localStatus(item))
            if let date = item.localDate {
                LabeledContent("Last change on this device", value: date.formatted(date: .abbreviated, time: .shortened))
            }
            LabeledContent("iCloud", value: item.remoteLabel ?? (item.remoteDeleted ? String(localized: "Deleted") : String(localized: "Unverified")))
            LabeledContent("Saved iCloud versions", value: String(item.versionCount))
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
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("conflict.shortcutsID")
            Text("Compare this ID with Shortcuts ID in account details on a device where the code works.")
                .foregroundStyle(.secondary)
        }
        .font(.footnote)
        if !item.isPostponed, item.issue != .pending {
            if let choice = item.repair {
                Button(choice == .repairFromDevice ? String(localized: "Replace iCloud copy") : String(localized: "Restore from iCloud")) {
                    choose(item, choice)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Text("If another device can read this account, export an encrypted backup there and import it here. Then check again.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button("Postpone on this device") { postpone(item, true) }
                .buttonStyle(.borderless)
            Text("Keeps both copies unchanged. You can reopen this record in Settings.")
                .font(.footnote).foregroundStyle(.secondary)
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
