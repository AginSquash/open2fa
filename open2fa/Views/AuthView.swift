//
//  AuthView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 11.04.2022.
//  Copyright © 2022 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI

struct AuthView: View {
    @EnvironmentObject var core_driver: Core2FA_ViewModel
    @Environment(\.dismiss) private var dismiss
    @State var isEnableLocalKeyChain: Bool = UserDefaultsService.get(key: .storageLocalKeychainEnable)
    
    var serviceUUID: String
    
    @State private var enteredPassword: String = ""
    @State private var isUnlocked: Bool = false
    @State private var showPasswordError: Bool = false
    @State private var isCloseExport: Bool = false
    @State private var isChecking = false

    private func tryUnlock() {
        guard !isChecking, !enteredPassword.isEmpty else { return }
        isChecking = true
        let password = enteredPassword
        Task {
            let isValid = await core_driver.verifyPassword(password)
            isChecking = false
            if isValid {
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
                    onSubmit: tryUnlock,
                    onBiometric: auth
                )
                NavigationLink(
                    destination:
                        ExportServiceView(serviceUUID: serviceUUID, isCloseExport: $isCloseExport)
                        .environmentObject(core_driver)
                        .navigationBarTitle("")
                        .navigationBarHidden(true),
                    isActive: $isUnlocked,
                               label: {
                    Button("Unlock", action: tryUnlock)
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
                    .keyboardShortcut(.cancelAction)
                }
            })
        }
    }
    
    func auth() {
        Task {
            guard let isAuth = try? await BiometricAuthService.tryBiometricAuth() else {
                return _debugPrint("Error on Auth");
            }
            self.isUnlocked = isAuth
        }
    }
}

struct AuthView_Previews: PreviewProvider {
    static var previews: some View {
        let core_driver = Core2FA_ViewModel.TestModel
        if let firstID = core_driver.codes.first?.id {
            AuthView(serviceUUID: firstID).environmentObject(core_driver)
        }
    }
}
