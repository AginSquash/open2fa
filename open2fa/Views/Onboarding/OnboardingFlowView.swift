import SwiftUI

/// Coordinates the 3-step Calm Vault onboarding flow (`Welcome -> Password -> Setup`),
/// plus `RestoreOptionsSheet` and file import.
struct OnboardingFlowView: View {
    enum Step {
        case welcome
        case password
        case setup
    }

    @ObservedObject var vm: LoginViewModel
    let app: AppModel

    @State private var step: Step = .welcome
    @State private var showRestoreSheet = false
    @State private var showFileImport = false
    @State private var cloudRestoreMessage: String?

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
        .sheet(isPresented: $showRestoreSheet) {
            RestoreOptionsSheet(
                onRestoreFromCloud: handleManualCloudRestore,
                onImportFromFile: { showFileImport = true }
            )
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .navigationDestination(isPresented: $showFileImport) {
            ImportView(app: app, merge: false, importedSuccessfully: vm.importHandler)
        }
        .alert("iCloud", isPresented: Binding(get: { cloudRestoreMessage != nil }, set: { if !$0 { cloudRestoreMessage = nil } })) {
            Button("OK", role: .cancel) { cloudRestoreMessage = nil }
        } message: {
            Text(cloudRestoreMessage ?? "")
        }
    }

    private func handleManualCloudRestore() {
        Task { @MainActor in
            let found = await vm.checkCloudForManualRestore()
            if !found {
                cloudRestoreMessage = String(localized: "No Open2FA vault was found in iCloud.")
            }
        }
    }
}
