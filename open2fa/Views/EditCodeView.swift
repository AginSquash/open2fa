//
//  EditCodeView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 07.01.2022.
//  Copyright © 2022 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI

struct EditCodeView: View {
    @Environment(AppModel.self) private var app
    
    @Environment(\.dismiss) private var dismiss
    
    var service: AccountCurrentCode
    
    @State private var name = String()
    @State private var issuer = String()
    @State private var error: String? = nil
    @State private var deleteThisService = false
    
    @State private var digits = 6
    @State private var period = 30
    @State private var algorithm = OTPHashAlgorithm.sha1
    @State private var tags = ""
    @State private var steam = false
    @State private var showAuth: Bool = false
    @FocusState private var field: Field?
    private enum Field { case name, issuer }
    
    var body: some View {
        Group {
            Form {
                Section(header: Text("Name of your account").font(.callout).padding(.top)) {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier("edit.name")
                        .focused($field, equals: .name).submitLabel(.next).onSubmit { field = .issuer }
                }
                
                Section(header: Text("Issuer").font(.callout)) {
                    TextField("Issuer", text: $issuer)
                        .accessibilityIdentifier("edit.issuer")
                        .focused($field, equals: .issuer).submitLabel(.done).onSubmit(save)
                }
                
                Section(header: Text("Your secret code").font(.callout), footer: Text(NSLocalizedString("Created on", comment: "Creation date") + " \(getParsedDate(date: service.creation_date))")) {
                    HStack {
                        Image(systemName: "circle.fill")
                        Image(systemName: "circle.fill")
                        Image(systemName: "circle.fill")
                        Image(systemName: "circle.fill")
                        
                        Spacer()
                        
                        Button(action: showSecret,
                               label: {
                                    Image(systemName: "eye.fill")
                                        .resizable()
                                        .scaledToFit()
                                        .frame(height: 20)
                                    }
                        )
                        .accessibilityIdentifier("edit.showSecret")
                    }
                    .font(.system(size: 6))
                    .foregroundColor(.secondary)
                }
                
                Section("Advanced") {
                    Picker("Digits", selection: $digits) {
                        Text("6").tag(6)
                        Text("7").tag(7)
                        Text("8").tag(8)
                    }
                    Stepper(value: $period, in: 1...300) { Text("Period: \(period) s") }
                    Picker("Algorithm", selection: $algorithm) {
                        Text("SHA1").tag(OTPHashAlgorithm.sha1)
                        Text("SHA256").tag(OTPHashAlgorithm.sha256)
                        Text("SHA512").tag(OTPHashAlgorithm.sha512)
                    }
                    TextField("Tags", text: $tags)
                        .accessibilityIdentifier("edit.tags")
                    Toggle("Steam Guard", isOn: $steam)
                }

                Section("Shortcuts") {
                    LabeledContent("Account ID", value: service.id)
                        .textSelection(.enabled)
                }
                Section {
                    saveButton
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { deleteButton }
        }
        .autofocus($field, .name)
        .navigationTitle("Account editing")
        .navigationBarTitleDisplayMode(.inline)
        .alert(item: $error) { error in
            Alert(title: Text("Error!"), message: Text(error), dismissButton: .default(Text("Ok")))
        }
        .sheet(isPresented: $showAuth, content: {
            AuthView(serviceUUID: service.id)
        })
    }
    
    var deleteButton: some View {
        Button(
            action: { self.deleteThisService = true },
            label: {
                Text("Delete")
                    .foregroundColor(.red)
            })
            .accessibilityIdentifier("edit.delete")
            .alert(isPresented: $deleteThisService) {
                Alert(title: Text("Are you sure want to delete \(name)?"), message: Text("This action is irreversible"),
                      primaryButton: .destructive(Text("Delete"), action: {
                        do {
                            guard let editor = app.editor else { throw AccountEditorError.locked }
                            try editor.delete(id: service.id)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                }),
                      secondaryButton: .cancel())
            }
    }
    
    func save() {
        if self.name.isEmpty {
            self.error = String(localized: "Name cannot be empty")
            return
        }
        
        guard let editor = app.editor, var account = app.codes.accountData(id: service.id) else {
            error = AccountEditorError.locked.localizedDescription
            return
        }
        let original = account
        let parsed_issuer = issuer.trimmingCharacters(in: .whitespaces)
        account.name = name
        account.issuer = parsed_issuer
        account.digits = digits
        account.period = period
        account.algorithm = algorithm
        account.steam = steam
        account.tags = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        do {
            if account != original { try editor.edit(account) }
            dismiss()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    var saveButton: some View {
        Button(action: save, label: {
            HStack {
                Spacer()
                Text("Save")
                Spacer()
            }
        } )
        .accessibilityIdentifier("edit.save")
        .keyboardShortcut(.defaultAction)
    }
    
    /// Custom back button
    /*
    var backButton: some View {
        Button(
            action: { dismiss() },
            label: {
                HStack {
                    Image(systemName: "chevron.left")
                        .imageScale(.large)
                    Text("Back")
                }
        })
    }
     */
    
    func showSecret() {
        // Code to hide keyboard
        let resign = #selector(UIResponder.resignFirstResponder)
        UIApplication.shared.sendAction(resign, to: nil, from: nil, for: nil)
        
        self.showAuth = true
    }
    
    init(service: AccountCurrentCode) {
        self.service = service
        
        self._name = State(wrappedValue: service.name)
        self._issuer = State(wrappedValue: service.issuer)
        self._digits = State(wrappedValue: service.digits)
        self._period = State(wrappedValue: service.period)
        self._algorithm = State(wrappedValue: service.algorithm)
        self._tags = State(wrappedValue: service.tags.joined(separator: ", "))
        self._steam = State(wrappedValue: service.steam)
    }
    
    func getParsedDate(date: Date) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .long
        dateFormatter.timeStyle = .medium
        
        return dateFormatter.string(from: date)
    }
}

struct EditCodeView_Previews: PreviewProvider {
    static var previews: some View {
        let service = AccountCurrentCode(id: "id", type: .TOTP, name: "Name", issuer: "Issuer", currentCode: "123456", creation_date: Date())
        return EditCodeView(service: service).environment(AppModel.preview())
    }
}
