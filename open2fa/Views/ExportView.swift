//
//  ExportView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 24.06.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI
import UniformTypeIdentifiers

struct ExportView: View {
    
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: ExportViewModel
    @FocusState private var passwordFocused: Bool

    init(app: AppModel) {
        _viewModel = StateObject(wrappedValue: ExportViewModel(app: app))
    }
    
    var body: some View {
        return Form {
            Section {
                VStack(alignment: .leading, spacing: 15) {
                    Text("For your protection, we need to identify you. Please enter your password below.")
                }
                SecureField("Password", text: $viewModel.passwordEntered)
                    .accessibilityIdentifier("export.password")
                    .focused($passwordFocused)
                    .submitLabel(.go)
                    .onSubmit {
                        if !viewModel.passwordEntered.isEmpty { viewModel.exportButtonAction() }
                    }
            }
            
            Section {
                Text("🔐 All your codes will remain encrypted with AES-256")
            }
            
            Button(action: { viewModel.exportButtonAction() }, label: {
                HStack {
                    Spacer()
                    if viewModel.isExporting {
                        ProgressView()
                    } else {
                        Text("Export")
                            .foregroundColor(
                                viewModel.passwordEntered.isEmpty ? .secondary : .red
                            )
                    }
                    Spacer()
                }
            })
            .keyboardShortcut(.defaultAction)
            .disabled(viewModel.passwordEntered.isEmpty || viewModel.isExporting)
            .accessibilityIdentifier("export.submit")
        }
#if os(iOS) && !targetEnvironment(macCatalyst)
        .padding([.top], 1) //Fix for bug with form in center of screen, not on top
#endif
        .autofocus($passwordFocused)
        .navigationBarTitle("Export", displayMode: .inline)
        .alert(item: $viewModel.exportResult) { alert in
            Alert(title: Text(alert.title), 
                  message: Text(alert.message),
                  dismissButton: 
                    .default(Text("OK"),
                             action: { isDismiss(alert.isSuccessful) })
            )
        }
        .fileExporter(
            isPresented: $viewModel.showExportView,
            document: viewModel.encryptedFile,
            contentType: .o2fa,
            defaultFilename: "encrypted", 
            onCompletion: viewModel.exportHandler)
    }
    
    func isDismiss(_ input: Bool) {
        if input {
            dismiss()
        }
    }
}

struct ExportView_Previews: PreviewProvider {
    static var previews: some View {
        ExportView(app: .preview())
    }
}
