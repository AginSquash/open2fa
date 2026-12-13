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
                ForEach(comparisons) { item in
                    Section {
                        if item.canChoose {
                            LabeledContent("On this device", value: item.localLabel ?? String(localized: "Deleted"))
                            LabeledContent("iCloud", value: item.remoteLabel ?? String(localized: "Deleted"))
                            if item.involvesDeletion { Text("One copy was deleted.") }
                            else if item.differentSecrets { Text("The secrets differ.") }
                            else { Text("Account details or counters differ.") }
                            Text("Keep sends this version to your other devices. Using iCloud replaces this device’s copy.")
                                .font(.footnote).foregroundStyle(.secondary)
                            Button("Keep on this device") { choose(item, .local) }
                            Button("Use iCloud copy") { choose(item, .remote) }
                        } else {
                            if let label = item.localLabel ?? item.remoteLabel { Text(label) }
                            Text("One version could not be verified. Sync for this account is paused.")
                            Button("Check again") { choose(item, .retry) }
                        }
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
            Alert(title: action.deletes ? Text("Delete on all devices?") : Text("Restore on all devices?"),
                  primaryButton: .destructive(Text("Apply decision")) { apply(action) },
                  secondaryButton: .cancel())
        }
        .onChange(of: settings.conflictVersion, initial: true) { _, _ in reload() }
        .onChange(of: app.codes.isActive) { _, active in
            if !active { comparisons = []; decision = nil; dismiss() }
        }
        .onDisappear { comparisons = []; decision = nil }
    }

    private func reload() {
        guard app.codes.isActive else { comparisons = []; return }
        do { comparisons = try settings.cloudConflicts() }
        catch { comparisons = []; self.error = error.localizedDescription }
    }

    private func choose(_ item: CloudConflict, _ choice: CloudConflict.Choice) {
        let action = Decision(item: item, choice: choice)
        if item.involvesDeletion && choice != .retry { decision = action }
        else { apply(action) }
    }

    private func apply(_ action: Decision) {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do { try await settings.resolve(action.item, choice: action.choice) }
            catch AccountEditorError.changed {
                error = String(localized: "Review the latest versions before choosing again.")
            } catch { self.error = error.localizedDescription }
            reload()
        }
    }
}
