import SwiftUI

/// Reusable 4-segment strength meter and 3-rule live checklist driven by `PasswordPolicy.evaluate(_:)`.
struct PasswordChecklistCard: View {
    let password: String
    var policyHintAccessibilityID: String? = AccessibilityID.loginPolicy
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.calmReduceMotion) private var reduceMotion

    private var evaluation: PasswordEvaluation {
        PasswordPolicy.evaluate(password)
    }

    private var strengthLabel: String {
        switch evaluation.strengthLevel {
        case 0: return L10n.Password.empty
        case 1: return L10n.Password.weak
        case 2: return L10n.Password.fair
        case 3: return L10n.Password.good
        default: return L10n.Password.strong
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
        let labelLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(1...4, id: \.self) { level in
                        Capsule()
                            .fill(level <= evaluation.strengthLevel ? activeBarColor : CalmColor.surfaceSubtle)
                            .frame(height: 5)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: evaluation.strengthLevel)

                labelLayout {
                    Text(strengthLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(evaluation.strengthLevel == 1 ? CalmColor.expiring : CalmColor.ink)
                        .layoutPriority(1)
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    if !password.isEmpty, !evaluation.isValid, let reason = PasswordPolicy.rejectionReason(password) {
                        Text(reason.message)
                            .font(.caption)
                            .foregroundStyle(CalmColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier(policyHintAccessibilityID ?? AccessibilityID.loginPolicy)
                    }
                }
            }

            CalmCard(contentPadding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
                VStack(alignment: .leading, spacing: 10) {
                    ruleRow(satisfied: evaluation.hasMinLength, text: L10n.Password.minimumLength)
                    ruleRow(satisfied: evaluation.hasEnoughUniqueChars, text: L10n.Password.uniqueCharacters)
                    ruleRow(satisfied: !password.isEmpty && evaluation.isNotCommon, text: L10n.Password.uncommon)
                }
            }
        }
    }

    private func ruleRow(satisfied: Bool, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: satisfied ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(satisfied ? CalmColor.copied : CalmColor.secondary.opacity(0.5))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: satisfied)

            Text(text)
                .font(.footnote.weight(satisfied ? .medium : .regular))
                .foregroundStyle(satisfied ? CalmColor.ink : CalmColor.secondary)

            Spacer()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(Text(text))
        .accessibilityValue(satisfied ? Text(L10n.Password.met) : Text(L10n.Password.notMet))
    }
}
