import SwiftUI

/// Coordinates the 3-step Calm Vault onboarding flow (`Welcome -> Password -> Setup`),
/// plus `RestoreOptionsSheet` and file import.
struct OnboardingFlowView: View {
    enum Step {
        case welcome
        case password
        case setup
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject var vm: LoginViewModel
    let app: AppModel

    @State private var step: Step = .welcome
    private enum RestoreMethod { case file, cloud }
    @State private var restoreMethod: RestoreMethod?
    @State private var showRestoreSheet = false
    @State private var showFileImport = false
    private struct RestoreFailure: Identifiable {
        let id = UUID()
        let message: String
    }
    @State private var checkingCloud = false
    @State private var cloudFailure: RestoreFailure?

    var body: some View {
        Group {
            switch step {
            case .welcome:
                OnboardingWelcomeView(
                    onCreateVault: { step = .password },
                    onRestore: { showRestoreSheet = true }
                )
            case .password:
                OnboardingPasswordView(
                    vm: vm,
                    onBack: { step = .welcome },
                    onContinue: { step = .setup }
                )
            case .setup:
                OnboardingSetupStepView(
                    vm: vm,
                    onBack: { step = .password }
                )
            }
        }
        .sheet(isPresented: $showRestoreSheet, onDismiss: startRestore) {
            RestoreOptionsSheet(
                onRestoreFromCloud: { restoreMethod = .cloud },
                onImportFromFile: { restoreMethod = .file }
            )
            .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .navigationDestination(isPresented: $showFileImport) {
            ImportView(app: app) { vm.importHandler(true) }
        }
        .disabled(checkingCloud)
        .overlay {
            if checkingCloud {
                ProgressView(L10n.Cloud.checking)
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        // A fast retry can return the very same error before the original
        // alert has closed. Start after the state update and give each failure
        // its own identity so the presentation cannot be lost.
        .task(id: checkingCloud) {
            guard checkingCloud else { return }
            let result = await vm.checkCloudForManualRestore()
            guard !Task.isCancelled else { return }
            checkingCloud = false
            if let message = result.message { cloudFailure = RestoreFailure(message: message) }
        }
        .alert(item: $cloudFailure) { failure in
            Alert(title: Text(L10n.Cloud.title), message: Text(failure.message),
                  primaryButton: .default(Text(L10n.Common.retry)) { checkingCloud = true },
                  secondaryButton: .cancel(Text(L10n.Common.cancel)))
        }
    }

    // Present the next destination only after the options sheet has finished closing.
    private func startRestore() {
        defer { restoreMethod = nil }
        switch restoreMethod {
        case .cloud: checkingCloud = true
        case .file: showFileImport = true
        case nil: break
        }
    }
}
