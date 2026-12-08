//
//  AuthView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 11.04.2022.
//  Copyright © 2022 Vlad Vrublevsky. All rights reserved.
//

import LocalAuthentication
import SwiftUI

struct AuthView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    private var isEnableLocalKeyChain: Bool { app.dependencies.preferences.get(key: .storageLocalKeychainEnable) }
    
    var serviceUUID: String
    
    @State private var enteredPassword: String = ""
    @State private var isUnlocked: Bool = false
    @State private var authorization: SettingsModel.SecretAuthorization?
    @State private var showPasswordError: Bool = false
    @State private var isCloseExport: Bool = false
    @State private var isChecking = false

    private func tryUnlock() {
        guard !isChecking, !enteredPassword.isEmpty else { return }
        isChecking = true
        let password = enteredPassword
        Task {
            authorization = try? await app.settings?.authorizeSecret(id: serviceUUID, password: password)
            isChecking = false
            if authorization != nil {
                enteredPassword = ""
                isUnlocked = true
            } else {
                enteredPassword = ""
                showPasswordError = true
            }
        }
    }
    
    var body: some View {
        NavigationStack {
            VStack {
                Text("Please, enter your password")
                SecureEntryView(
                    text: $enteredPassword,
                    prompt: "Password",
                    showsBiometric: isEnableLocalKeyChain,
                    fieldIdentifier: "auth.password",
                    onSubmit: tryUnlock,
                    onBiometric: auth
                )
                NavigationLink(
                    destination:
                        ExportServiceView(serviceUUID: serviceUUID, authorization: authorization, isCloseExport: $isCloseExport)
                        .navigationBarTitle("")
                        .navigationBarHidden(true),
                    isActive: $isUnlocked,
                               label: {
                    Button("Unlock", action: tryUnlock)
                    .accessibilityIdentifier("auth.unlock")
                    .keyboardShortcut(.defaultAction)
                    .disabled(isChecking || enteredPassword.isEmpty)
                })
                
            }
            .padding()
            .navigationTitle("Authentication")
            .onAppear(perform: {
                if isCloseExport {
                    dismiss()
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now()+0.1, execute: auth)
            })
            .alert(isPresented: $showPasswordError) {
                Alert(title: Text("Error"), message: Text("Password is incorrect"), dismissButton: .default(Text("Retry"), action: { self.enteredPassword = "" }))
            }
            .toolbar(content: {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: {
                        dismiss()
                    }, label: {
                        Text("Close")
                    })
                    .accessibilityIdentifier("auth.close")
                    .keyboardShortcut(.cancelAction)
                }
            })
        }
    }
    
    func auth() {
        guard isEnableLocalKeyChain, !isChecking else { return }
        isChecking = true
        Task {
            defer { isChecking = false }
            authorization = try? await app.settings?.authorizeSecret(id: serviceUUID, biometrics: app.dependencies.biometrics)
            isUnlocked = authorization != nil
        }
    }
}

struct AuthView_Previews: PreviewProvider {
    static var previews: some View {
        AuthView(serviceUUID: "preview").environment(AppModel.preview())
    }
}

struct SecureEntryView: View {
    @Binding var text: String
    var prompt: LocalizedStringKey
    var showsBiometric: Bool = false
    var fieldIdentifier: String = "login.password"
    var onSubmit: () -> Void
    var onBiometric: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        VStack {
            SecureField(prompt, text: $text)
                .accessibilityIdentifier(fieldIdentifier)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .submitLabel(.go)
                .onSubmit(onSubmit)
            if showsBiometric {
                Text("- or -")
                    .foregroundColor(.secondary)
                    .padding(.top, 8)
                Button(action: onBiometric) {
                    HStack {
                        Text("Retry")
                        Image(systemName: Self.biometricSymbol)
                            .resizable()
                            .frame(width: 30, height: 30)
                    }
                }
                .accessibilityIdentifier("login.biometricRetry")
            }
        }
        .autofocus($focused)
    }

    static var biometricSymbol: String {
        let raw = LAContext().biometricType.rawValue.lowercased()
        return raw.isEmpty ? "faceid" : raw
    }
}
