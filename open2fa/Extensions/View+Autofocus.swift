//
//  View+Autofocus.swift
//  open2fa
//
//  On the Mac the first field of a form should be ready for typing. On iPhone an unrequested keyboard
//  is more annoying than helpful (and fights the Face ID prompt), so this does nothing there.
//  `.defaultFocus` is not reliable for this on Catalyst, hence the explicit assignment.
//

import SwiftUI

private struct AutofocusModifier<Value: Hashable>: ViewModifier {
    let focus: FocusState<Value>.Binding
    let initial: Value
    let value: Value

    func body(content: Content) -> some View {
        if CalmLayout.usesDesktopLayout {
            content.task {
                try? await Task.sleep(for: .milliseconds(250))
                // Do not steal focus after dismissal or a switch to another field.
                guard !Task.isCancelled, focus.wrappedValue == initial else { return }
                focus.wrappedValue = value
            }
        } else {
            content
        }
    }
}

extension View {
    func autofocus<Value: Hashable>(_ focus: FocusState<Value?>.Binding, _ value: Value) -> some View {
        modifier(AutofocusModifier(focus: focus, initial: nil, value: value))
    }

    func autofocus(_ focus: FocusState<Bool>.Binding) -> some View {
        modifier(AutofocusModifier(focus: focus, initial: false, value: true))
    }
}
