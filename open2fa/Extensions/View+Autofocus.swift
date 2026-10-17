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
    var focus: FocusState<Value?>.Binding
    let value: Value

    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        content.task {
            try? await Task.sleep(for: .milliseconds(250))
            focus.wrappedValue = value
        }
        #else
        content
        #endif
    }
}

private struct AutofocusFlagModifier: ViewModifier {
    var focus: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        content.task {
            try? await Task.sleep(for: .milliseconds(250))
            focus.wrappedValue = true
        }
        #else
        content
        #endif
    }
}

extension View {
    func autofocus<Value: Hashable>(_ focus: FocusState<Value?>.Binding, _ value: Value) -> some View {
        modifier(AutofocusModifier(focus: focus, value: value))
    }

    func autofocus(_ focus: FocusState<Bool>.Binding) -> some View {
        modifier(AutofocusFlagModifier(focus: focus))
    }
}
