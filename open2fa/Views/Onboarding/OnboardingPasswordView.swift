import SwiftUI

/// Step 2 of onboarding (`Col 13 · Onboarding Password`) with live `PasswordPolicy` checklist.
struct OnboardingPasswordView: View {
    @ObservedObject var vm: LoginViewModel
    let onBack: () -> Void
    let onContinue: () -> Void

    @FocusState private var field: Field?
    private enum Field { case password, confirm }

    private var evaluation: PasswordEvaluation {
        PasswordPolicy.evaluate(vm.enteredPassword)
    }

    private var mismatchError: String? {
        guard !vm.enteredPasswordSecond.isEmpty, !VaultCryptography.passwordsMatch(vm.enteredPassword, vm.enteredPasswordSecond) else {
            return nil
        }
        return String(localized: "Passwords don't match")
    }

    private var canContinue: Bool {
        evaluation.isValid && VaultCryptography.passwordsMatch(vm.enteredPassword, vm.enteredPasswordSecond) && !vm.enteredPassword.isEmpty
    }

    var body: some View {
        ZStack {
            CalmColor.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                OnboardingStepHeader(currentStep: 2, totalSteps: 3, onBack: onBack)

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Create a master password")
                                .font(CalmTypography.pageTitle)
                                .foregroundStyle(CalmColor.ink)

                            Text("This password encrypts your vault and cannot be recovered if lost.")
                                .font(.subheadline)
                                .foregroundStyle(CalmColor.secondary)
                        }
                        .padding(.top, 4)

                        CalmTextField(
                            title: "Please create password",
                            text: $vm.enteredPassword,
                            isSecure: true,
                            accessibilityID: AccessibilityID.loginPassword,
                            submitLabel: .next,
                            onSubmit: { field = .confirm }
                        )
                        .focused($field, equals: .password)

                        PasswordChecklistCard(
                            password: vm.enteredPassword,
                            policyHintAccessibilityID: AccessibilityID.loginPolicy
                        )

                        CalmTextField(
                            title: "Re-enter password",
                            text: $vm.enteredPasswordSecond,
                            isSecure: true,
                            errorMessage: mismatchError,
                            accessibilityID: AccessibilityID.loginConfirm,
                            submitLabel: .go,
                            onSubmit: { if canContinue { onContinue() } }
                        )
                        .focused($field, equals: .confirm)

                        Button("Continue", action: onContinue)
                            .buttonStyle(.calmPrimary(height: 52))
                            .disabled(!canContinue)
                            .accessibilityIdentifier(AccessibilityID.onboardingContinue)
                            .keyboardShortcut(.defaultAction)
                            .padding(.top, 4)
                    }
                    .padding(.horizontal, CalmLayout.screenHorizontalPadding)
                    .padding(.bottom, 32)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .autofocus($field, .password)
    }
}

/// Shared 3-segment onboarding progress header with circular glass back button.
struct OnboardingStepHeader: View {
    let currentStep: Int
    let totalSteps: Int
    let onBack: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
            }
            .buttonStyle(.calmCircleGlass(size: 40))
            .accessibilityLabel(String(localized: "Back"))

            HStack(spacing: 6) {
                ForEach(1...totalSteps, id: \.self) { step in
                    Capsule()
                        .fill(step <= currentStep ? CalmColor.ink : CalmColor.surfaceSubtle)
                        .frame(height: 4)
                }
            }
            .frame(maxWidth: 160)

            Spacer()

            Text("\(currentStep) / \(totalSteps)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(CalmColor.secondary)
        }
        .padding(.horizontal, CalmLayout.screenHorizontalPadding)
        .padding(.vertical, 10)
    }
}
