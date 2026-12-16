import SwiftUI

/// The caption and padding belong to the same tap target as the input.
struct CalmFieldRow<Field: Hashable, Content: View>: View {
    let title: LocalizedStringKey
    let focus: FocusState<Field?>.Binding
    let value: Field
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(CalmColor.secondary)
            content().focused(focus, equals: value)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: CalmLayout.minTapTarget, alignment: .leading)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded {
            if focus.wrappedValue != value { focus.wrappedValue = value }
        })
    }
}

/// Calm Vault text / password input with optional visibility toggle and inline error styling.
struct CalmTextField: View {
    enum TitlePlacement { case automatic, above, external }

    let title: LocalizedStringKey
    @Binding var text: String
    var isSecure: Bool = false
    var titlePlacement: TitlePlacement = .automatic
    var errorMessage: String? = nil
    var accessibilityID: String? = nil
    var errorAccessibilityID: String? = nil
    var submitLabel: SubmitLabel = .done
    var keyboardType: UIKeyboardType = .default
    var autocapitalization: TextInputAutocapitalization = .sentences
    var disableAutocorrection: Bool = false
    var onSubmit: () -> Void = {}

    @State private var isRevealed = false
    @Environment(\.dynamicTypeSize) private var typeSize

    // At accessibility sizes a single-line prompt can shrink or truncate.
    // Keep an explicit label above the field unless the form supplies one.
    private var needsHeading: Bool {
        titlePlacement == .above || (titlePlacement == .automatic && typeSize.isAccessibilitySize)
    }

    private var prompt: Text? {
        guard !needsHeading, !typeSize.isAccessibilitySize else { return nil }
        return Text(title).foregroundColor(CalmColor.secondary)
    }

    private var hasError: Bool {
        if let errorMessage, !errorMessage.isEmpty { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if needsHeading {
                CalmSectionHeader(title)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 10) {
                inputField
                    .font(.body)
                    .foregroundStyle(CalmColor.ink)
                    .accessibilityLabel(Text(title))
                    .frame(minHeight: CalmLayout.minTapTarget)
                    .contentShape(Rectangle())
                    .submitLabel(submitLabel)
                    .keyboardType(keyboardType)
                    .textInputAutocapitalization(isSecure ? .never : autocapitalization)
                    .autocorrectionDisabled(disableAutocorrection || isSecure)
                    .onSubmit(onSubmit)

                if isSecure {
                    Button {
                        isRevealed.toggle()
                    } label: {
                        Image(systemName: isRevealed ? "eye.slash" : "eye")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(CalmColor.secondary)
                            .frame(width: CalmLayout.minTapTarget, height: CalmLayout.minTapTarget)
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
                        .accessibilityHidden(true)
                    Text(errorMessage)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(errorAccessibilityID ?? AccessibilityID.loginInlineError)
                }
                .foregroundStyle(CalmColor.expiring)
                .padding(.horizontal, 4)
            }
        }
    }

    @ViewBuilder
    private var inputField: some View {
        if isSecure && !isRevealed {
            if let accessibilityID {
                SecureField("", text: $text, prompt: prompt)
                    .accessibilityIdentifier(accessibilityID)
            } else {
                SecureField("", text: $text, prompt: prompt)
            }
        } else {
            if let accessibilityID {
                TextField("", text: $text, prompt: prompt)
                    .accessibilityIdentifier(accessibilityID)
            } else {
                TextField("", text: $text, prompt: prompt)
            }
        }
    }
}
