import SwiftUI

struct CloudConflictLabel: View {
    let count: Int

    var body: some View {
        Label(L10n.Conflicts.review(count),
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
                if comparisons.isEmpty && error == nil { Text(L10n.Conflicts.empty) }
                ForEach(comparisons.filter { $0.canChoose && !$0.isPostponed }) { item in
                    Section {
                        comparison(L10n.Conflicts.local, item.localLabel ?? L10n.Conflicts.deleted)
                        comparison(L10n.Cloud.title, item.remoteLabel ?? L10n.Conflicts.deleted)
                        if item.involvesDeletion { Text(L10n.Conflicts.copyDeleted) }
                        else if item.differentSecrets { Text(L10n.Conflicts.secretsDiffer) }
                        else { Text(L10n.Conflicts.detailsDiffer) }
                        Text(L10n.Conflicts.resolutionHint)
                            .font(.footnote).foregroundStyle(CalmColor.secondary)
                        Button(L10n.Conflicts.keepLocal) { choose(item, .local) }
                        Button(L10n.Conflicts.useCloud) { choose(item, .remote) }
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
                            Text(L10n.Conflicts.paused)
                                .foregroundStyle(CalmColor.secondary)
                        }
                    }
                }
                let postponed = comparisons.filter(\.isPostponed)
                if !postponed.isEmpty {
                    Section {
                        ForEach(postponed) { item in pausedRow(item) }
                    } header: {
                        Text(L10n.Conflicts.postponed).textCase(nil).foregroundStyle(CalmColor.secondary)
                    } footer: {
                        Text(L10n.Conflicts.postponedHint)
                            .foregroundStyle(CalmColor.secondary)
                    }
                }
            }
        }
        .tint(CalmColor.ink)
        .disabled(busy)
        .navigationTitle(L10n.Conflicts.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L10n.Conflicts.decideLater) { dismiss() }
            }
        }
        .alert(item: $decision) { action in
            if action.choice == .repairFromDevice {
                return Alert(title: Text(L10n.Conflicts.confirmReplace),
                    message: Text(L10n.Conflicts.replaceWarning),
                    primaryButton: .destructive(Text(L10n.Conflicts.replaceCloud)) { apply(action) }, secondaryButton: .cancel())
            }
            if action.choice == .repairFromCloud {
                return Alert(title: Text(L10n.Conflicts.confirmCloudRestore),
                    message: Text(L10n.Conflicts.restoreWarning),
                    primaryButton: .destructive(Text(L10n.Cloud.restoreFromCloud)) { apply(action) }, secondaryButton: .cancel())
            }
            return Alert(title: action.deletes ? Text(L10n.Conflicts.confirmDelete) : Text(L10n.Conflicts.confirmRestore),
                         primaryButton: .destructive(Text(L10n.Conflicts.apply)) { apply(action) },
                         secondaryButton: .cancel())
        }
        .onChange(of: settings.conflictVersion, initial: true) { _, _ in reload() }
        .onChange(of: app.codes.isActive) { _, active in
            if !active { comparisons = []; decision = nil; dismiss() }
        }
        .onDisappear { comparisons = []; decision = nil }
    }

    private func comparison(_ title: String, _ value: String) -> some View {
        LabeledContent(title) { Text(value).foregroundStyle(CalmColor.secondary) }
    }

    private func recoveryAction(_ title: String, action: @escaping () -> Void) -> some View {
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
        let reference = L10n.Conflicts.record(Int(item.reference))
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
                    recoveryAction(L10n.Conflicts.reviewNow) { postpone(item, false) }
                } else {
                    recoveryAction(L10n.Conflicts.checkAgain) { choose(item, .retry) }
                        .accessibilityHint(Text(label ?? reference))
                }
            }
            if recheckedID == item.id {
                Text(L10n.Conflicts.stillPaused)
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
                comparison(L10n.Conflicts.lastName, previous)
            }
            comparison(L10n.Conflicts.local, item.localLabel ?? localStatus(item))
            if let date = item.localDate {
                comparison(L10n.Conflicts.lastChange, date.formatted(date: .abbreviated, time: .shortened))
            }
            comparison(L10n.Cloud.title, item.remoteLabel ?? (item.remoteDeleted ? L10n.Conflicts.deleted : L10n.Conflicts.unverified))
            comparison(L10n.Conflicts.versions, String(item.versionCount))
            Button {
                SensitivePasteboard.copy(item.id, lifetime: 60)
                copiedID = item.id
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.on.doc")
                        Text(copiedID == item.id ? L10n.Codes.copied : L10n.Account.shortcutsId)
                    }
                    Text(item.id).font(.caption.monospaced()).foregroundStyle(.primary)
                }
                .frame(minHeight: CalmLayout.minTapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier(AccessibilityID.conflictShortcutsID)
            Text(L10n.Conflicts.compareId)
                .foregroundStyle(CalmColor.secondary)
        }
        .font(.footnote)
        if !item.isPostponed, item.issue != .pending {
            if let choice = item.repair {
                Button(choice == .repairFromDevice ? L10n.Conflicts.replaceCloud : L10n.Cloud.restoreFromCloud) {
                    choose(item, choice)
                }
                .buttonStyle(.calmPrimary(height: CalmLayout.minTapTarget))
            } else {
                Text(L10n.Conflicts.recoveryHint)
                    .font(.footnote).foregroundStyle(CalmColor.secondary)
            }
            recoveryAction(L10n.Conflicts.postpone) { postpone(item, true) }
            Text(L10n.Conflicts.postponeHint)
                .font(.footnote).foregroundStyle(CalmColor.secondary)
        }
    }

    private func localStatus(_ item: CloudConflict) -> String {
        if !item.hasLocalCopy { return L10n.Conflicts.missingLocal }
        return item.localDeleted ? L10n.Conflicts.deleted : L10n.Conflicts.unverified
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
                error = L10n.Conflicts.reviewAgain
            } catch is AccountCloudRecord.InvalidRecord {
                expandedID = action.item.id
                error = L10n.Conflicts.damaged
            } catch { self.error = error.localizedDescription }
            reload()
        }
    }
}

private extension CloudConflict.Issue {
    var title: String {
        switch self {
        case .cloudCopy: L10n.Conflicts.unverifiedCloud
        case .deviceCopy: L10n.Conflicts.unverifiedLocal
        case .bothCopies: L10n.Conflicts.unverifiedBoth
        case .malformed: L10n.Conflicts.damaged
        case .noDeviceCopy: L10n.Conflicts.missingLocal
        case .pending: L10n.Conflicts.pending
        }
    }
}
