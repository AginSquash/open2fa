import SwiftUI

/// Calm Vault text / password input with optional visibility toggle and inline error styling.
struct CalmTextField: View {
    let title: LocalizedStringKey
    @Binding var text: String
    var isSecure: Bool = false
    var errorMessage: String? = nil
    var accessibilityID: String? = nil
    var errorAccessibilityID: String? = nil
    var submitLabel: SubmitLabel = .done
    var keyboardType: UIKeyboardType = .default
    var autocapitalization: TextInputAutocapitalization = .sentences
    var disableAutocorrection: Bool = false
    var onSubmit: () -> Void = {}

    @State private var isRevealed = false

    private var hasError: Bool {
        if let errorMessage, !errorMessage.isEmpty { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                inputField
                    .font(.body)
                    .foregroundStyle(CalmColor.ink)
                    .submitLabel(submitLabel)
                    .keyboardType(keyboardType)
                    .textInputAutocapitalization(autocapitalization)
                    .autocorrectionDisabled(disableAutocorrection || isSecure)
                    .onSubmit(onSubmit)

                if isSecure {
                    Button {
                        isRevealed.toggle()
                    } label: {
                        Image(systemName: isRevealed ? "eye.slash" : "eye")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(CalmColor.secondary)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isRevealed ? String(localized: "Hide password") : String(localized: "Show password"))
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .background(CalmColor.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        hasError ? CalmColor.expiring : CalmColor.surfaceBorder,
                        lineWidth: hasError ? 1.5 : 1
                    )
            )

            if let errorMessage, !errorMessage.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.footnote)
                    Text(errorMessage)
                        .font(.footnote)
                }
                .foregroundStyle(CalmColor.expiring)
                .padding(.horizontal, 4)
                .accessibilityIdentifier(errorAccessibilityID ?? AccessibilityID.loginInlineError)
            }
        }
    }

    @ViewBuilder
    private var inputField: some View {
        if isSecure && !isRevealed {
            if let accessibilityID {
                SecureField(title, text: $text)
                    .accessibilityIdentifier(accessibilityID)
            } else {
                SecureField(title, text: $text)
            }
        } else {
            if let accessibilityID {
                TextField(title, text: $text)
                    .accessibilityIdentifier(accessibilityID)
            } else {
                TextField(title, text: $text)
            }
        }
    }
}
