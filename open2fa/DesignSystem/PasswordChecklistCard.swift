import SwiftUI

/// Reusable 4-segment strength meter and 3-rule live checklist driven by `PasswordPolicy.evaluate(_:)`.
struct PasswordChecklistCard: View {
    let password: String
    var policyHintAccessibilityID: String? = AccessibilityID.loginPolicy

    private var evaluation: PasswordEvaluation {
        PasswordPolicy.evaluate(password)
    }

    private var strengthLabel: LocalizedStringKey {
        switch evaluation.strengthLevel {
        case 0: return "Enter a password"
        case 1: return "Weak"
        case 2: return "Fair"
        case 3: return "Good"
        default: return "Strong"
        }
    }

    private var activeBarColor: Color {
        switch evaluation.strengthLevel {
        case 0: return CalmColor.surfaceSubtle
        case 1: return CalmColor.expiring
        case 2: return CalmColor.accent
        case 3: return CalmColor.copied.opacity(0.85)
        default: return CalmColor.copied
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(1...4, id: \.self) { level in
                        Capsule()
                            .fill(level <= evaluation.strengthLevel ? activeBarColor : CalmColor.surfaceSubtle)
                            .frame(height: 5)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: evaluation.strengthLevel)

                HStack {
                    Text(strengthLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(evaluation.strengthLevel == 0 ? CalmColor.secondary : activeBarColor)
                    Spacer()
                    if !password.isEmpty, !evaluation.isValid, let reason = PasswordPolicy.rejectionReason(password) {
                        Text(LocalizedStringKey(reason))
                            .font(.caption)
                            .foregroundStyle(CalmColor.secondary)
                            .lineLimit(1)
                            .accessibilityIdentifier(policyHintAccessibilityID ?? AccessibilityID.loginPolicy)
                    }
                }
            }

            CalmCard(contentPadding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
                VStack(alignment: .leading, spacing: 10) {
                    ruleRow(satisfied: evaluation.hasMinLength, text: "At least 12 characters")
                    ruleRow(satisfied: evaluation.hasEnoughUniqueChars, text: "At least 4 different characters")
                    ruleRow(satisfied: !password.isEmpty && evaluation.isNotCommon, text: "Not a common password")
                }
            }
        }
    }

    private func ruleRow(satisfied: Bool, text: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            Image(systemName: satisfied ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(satisfied ? CalmColor.copied : CalmColor.secondary.opacity(0.5))
                .animation(.easeInOut(duration: 0.18), value: satisfied)

            Text(text)
                .font(.footnote.weight(satisfied ? .medium : .regular))
                .foregroundStyle(satisfied ? CalmColor.ink : CalmColor.secondary)

            Spacer()
        }
    }
}
