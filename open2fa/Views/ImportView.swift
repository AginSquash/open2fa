//
//  ImportView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 24.06.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI
import UniformTypeIdentifiers

struct ImportView: View {
    
    @Environment(\.dismiss) private var dismiss
    
    @StateObject var viewModel: ImportViewModel
    var importedSuccessfully: (Bool)->()
    @FocusState private var passwordFocused: Bool

    init(app: AppModel, merge: Bool = false, importedSuccessfully: @escaping (Bool) -> Void) {
        let model = ImportViewModel(app: app)
        model.mergeIntoOpenVault = merge
        _viewModel = StateObject(wrappedValue: model)
        self.importedSuccessfully = importedSuccessfully
    }

    private func startImport() {
        guard !viewModel.enteredPassword.isEmpty else { return }
        self.viewModel.showImportAction = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.viewModel.showImportAction = true
        }
    }
    
    var body: some View {
            Form {
                Section {
                    Text("If you have already used Open2FA, please enter your password and select the file using button below.")
                    Text("Old backups that used MD5 are accepted only as a one-time import and are re-encrypted.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Section {
                    SecureField("Password", text: $viewModel.enteredPassword)
                        .accessibilityIdentifier("import.password")
                        .focused($passwordFocused)
                        .submitLabel(.go)
                        .onSubmit(startImport)
                    VStack {
                        Toggle("🔐 Enable FaceID / TouchID", isOn: $viewModel.isEnableLocalKeyChain.animation(.default))
                            .accessibilityIdentifier("import.biometric")
                                
                        if viewModel.isEnableLocalKeyChain == false {
                            Text("FaceID and TouchID will be not available")
                                .foregroundColor(.secondary)
                        }
                    }
                }
                Section {
                    Button(action: startImport, label: {
                        Text("Import")
                    })
                    .keyboardShortcut(.defaultAction)
                    .disabled(viewModel.enteredPassword.isEmpty)
                    .accessibilityIdentifier("import.submit")
                }
                .navigationBarTitle("Import", displayMode: .inline)
                .alert(item: $viewModel.alertObject) { result in
                    Alert(title: Text(result.title), 
                          message: Text(result.message),
                          dismissButton: .default(Text("OK"), action: {
                        if result.isSuccessful {
                            self.importedSuccessfully(true)
                            dismiss()
                        }
                    }) )
                }
            }
            .autofocus($passwordFocused)
            .fileImporter(isPresented: $viewModel.showImportAction, allowedContentTypes: [.o2fa], onCompletion: viewModel.fileImportHandler)
    }
}

struct ImportView_Previews: PreviewProvider {
    static var previews: some View {
        ImportView(app: AppModel(dependencies: .preview()), importedSuccessfully: {_ in })
        
    }
}
