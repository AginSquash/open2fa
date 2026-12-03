//
//  AddCodeView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 06.06.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI
#if os(iOS) && !targetEnvironment(macCatalyst)
import AVFoundation
import CodeScanner
import UIKit
#endif

struct AddCodeView: View {
    struct AlertMessage: Identifiable {
        enum AlertMsgType {
            case Error
            case Successful
        }
        
        let id: UUID
        let type: AlertMsgType
        let message: String
        
        init(_ msg: String) {
            self.id = UUID()
            self.type = .Error
            self.message = msg
        }
        
        init(type: AlertMsgType, _ msg: String) {
            self.id = UUID()
            self.type = type
            self.message = msg
        }
    }
    
    @Environment(AppModel.self) private var app
    
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) var colorScheme
    
    @State private var name = String()
    @State private var issuer = String()
    @State private var code = String()
    @State private var alertMsg: AlertMessage? = nil
    @State private var showScaner = false
    @State private var isCodeScanned = false
    @State private var showImagePicker = false
    @State private var otpDigits = 6
    @State private var otpPeriod = 30
    @State private var otpAlgorithm = OTPHashAlgorithm.sha1
    @State private var otpType = OTP_Type.TOTP
    @State private var otpCounter = ""
    @State private var steam = false
    
    @FocusState private var field: Field?
    private enum Field { case name, issuer, code }

    private func save() {
        if self.name.isEmpty {
            self.alertMsg = AlertMessage(String(localized: "Name cannot be empty"))
            return
        }
        do {
            guard let editor = app.editor else { throw AccountEditorError.locked }
            let counterText = otpType == .HOTP && !otpCounter.isEmpty ? otpCounter : "0"
            guard let counter = UInt(counterText) else { throw OTPAuthURL.ParseError.invalidParameter("counter") }
            try editor.add(name: name, issuer: issuer, secret: code, digits: otpDigits, period: otpPeriod,
                               algorithm: otpAlgorithm, type: otpType, counter: counter, steam: steam)
            dismiss()
        } catch {
            alertMsg = AlertMessage((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    var body: some View {
        Group {
            Form {
                Section(header: Text("Name of your account").font(.callout).padding(.top)) {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier("add.name")
                        .focused($field, equals: .name).submitLabel(.next).onSubmit { field = .issuer }
                }
                
                Section(header: Text("Issuer").font(.callout)) {
                    TextField("Issuer", text: $issuer)
                        .accessibilityIdentifier("add.issuer")
                        .focused($field, equals: .issuer).submitLabel(.next).onSubmit { field = .code }
                }
                
                Section(header: Text("Your secret code").font(.callout)) {
                    TextField("Code", text: $code)
                        .accessibilityIdentifier("add.secret")
                        .foregroundColor(isCodeScanned ? .secondary : .primary)
                        .disableAutocorrection(true)
                        .disabled(isCodeScanned)
                        .focused($field, equals: .code).submitLabel(.done).onSubmit(save)
                }
                
                Section {
                    Button("Paste from clipboard", systemImage: "doc.on.clipboard", action: pasteFromClipboard)
                        .accessibilityIdentifier("add.paste")
                    Button("Choose QR image…", systemImage: "qrcode", action: { showImagePicker = true })
                } footer: {
                    Text("Paste an otpauth:// link or an image with a QR code.")
                }

                Section("Advanced") {
                    Picker("Type", selection: $otpType) {
                        Text("TOTP").tag(OTP_Type.TOTP)
                        Text("HOTP").tag(OTP_Type.HOTP)
                    }
                    .accessibilityIdentifier("add.type")
                    Picker("Digits", selection: $otpDigits) {
                        Text("6").tag(6)
                        Text("7").tag(7)
                        Text("8").tag(8)
                    }
                    .accessibilityIdentifier("add.digits")
                    Stepper(value: $otpPeriod, in: 1...300) {
                        Text("Period: \(otpPeriod) s")
                    }
                    .accessibilityIdentifier("add.period")
                    Picker("Algorithm", selection: $otpAlgorithm) {
                        Text("SHA1").tag(OTPHashAlgorithm.sha1)
                        Text("SHA256").tag(OTPHashAlgorithm.sha256)
                        Text("SHA512").tag(OTPHashAlgorithm.sha512)
                    }
                    .accessibilityIdentifier("add.algorithm")
                    if otpType == .HOTP {
                        TextField("Counter", text: $otpCounter)
                            .accessibilityIdentifier("add.counter")
                    }
                    Toggle("Steam Guard", isOn: $steam)
                        .accessibilityIdentifier("add.steam")
                }

                Section {
                    Button(action: save, label: { Text("Save") })
                        .accessibilityIdentifier("add.save")
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .autofocus($field, .name)
        .onAppear {
            self.startup()
        }
        .fileImporter(isPresented: $showImagePicker, allowedContentTypes: [.image], onCompletion: importImage)
        .navigationTitle("Adding new Account")
        .navigationBarTitleDisplayMode(.inline)
        .alert(item: $alertMsg) { alertMsg in
            if alertMsg.type == .Error {
                return Alert(title: Text("Alert!"), message: Text(alertMsg.message), dismissButton: .default(Text("Ok")))
            } else {
                return Alert(title: Text("Successful"), message: Text(alertMsg.message), dismissButton: .default(Text("Ok")) { dismiss() })
            }
        }
        .sheet(isPresented: $showScaner) {
            #if os(iOS) && !targetEnvironment(macCatalyst)
            NavigationStack {
                GeometryReader { geo in
            ZStack {
                if colorScheme == .light {
                Color(.sRGB, red: 242/255, green: 242/255, blue: 247/255, opacity: 1.0)
                    .edgesIgnoringSafeArea(.all)
                } else {
                    Color.black
                        .edgesIgnoringSafeArea(.all)
                }
                VStack {
                        CodeScannerView(codeTypes: [.qr], simulatedData: "otpauth://totp/Test?secret=2fafa") { alertObject in
                            switch alertObject {
                            case .success(let code):
                                self.showScaner = false
                                handleCode(code: code)
                            case .failure(let alertMsg):
                                _debugPrint(alertMsg.localizedDescription)
                            }
                        }
                        .frame(width: geo.size.width*0.9, height: geo.size.width*0.9, alignment: .center)
                        .clipShape(RoundedRectangle(cornerRadius: 25))
                        .padding(.top)
                    
                        Text("Please scan your QR code or close this view for manual input.")
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding()
                        
                        Spacer()
                    
                        Text("(◕‿◕)♡")
                            .font(.system(size: 48))
                            .foregroundColor(.secondary)
                            .padding()
                    
                        Spacer()
                    }
                }
                }
            .navigationBarItems(trailing: Button("Close", action: { self.showScaner = false }))
            .navigationBarTitle("Scan QR code", displayMode: .inline)
            }
            #endif
            
         }
    }
    
    func pasteFromClipboard() {
        let pasteboard = UIPasteboard.general
        if let text = pasteboard.string, text.contains("otpauth") {
            handleCode(code: text)
        } else if let image = pasteboard.image, let text = QRImageDecoder.decode(image).first {
            handleCode(code: text)
        } else {
            alertMsg = AlertMessage(NSLocalizedString("Nothing to paste", comment: ""))
        }
    }

    func importImage(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        if let data = try? Data(contentsOf: url), let text = QRImageDecoder.decode(data: data).first {
            handleCode(code: text)
        } else {
            alertMsg = AlertMessage(NSLocalizedString("No QR code found in the image", comment: ""))
        }
    }

    func startup() {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTesting") { return }
#endif
        #if os(iOS) && !targetEnvironment(macCatalyst)
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .denied || status == .restricted {
            self.showScaner = false
        } else {
            self.showScaner = true
        }
        #endif
        
    }
    
    func handleCode(code: String) {
        let parsed = code.trimmingCharacters(in: .whitespacesAndNewlines)

        if URLComponents(string: parsed)?.scheme?.lowercased() == "otpauth-migration" {
            let importResult = app.editor?.importFromGAuth(gauthString: parsed) ?? GAuthImportResult(imported: 0, skipped: 0, failed: 1)
            let kind: AlertMessage.AlertMsgType = importResult.failed == 0 ? .Successful : .Error
            alertMsg = AlertMessage(type: kind, importResult.summary)
            isCodeScanned = true
            return
        }

        do {
            let key = try OTPAuthURL(string: parsed)
            self.code = key.secret
            self.issuer = key.issuer
            self.name = key.name
            self.otpDigits = key.digits
            self.otpPeriod = key.period
            self.otpAlgorithm = key.algorithm
            self.otpType = key.type
            self.otpCounter = key.type == .HOTP ? String(key.counter) : ""
            self.steam = key.steam
            self.isCodeScanned = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            alertMsg = AlertMessage((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }
}

struct AddCodeView_Previews: PreviewProvider {
    static var previews: some View {
        return AddCodeView().environment(AppModel.preview())
    }
}

extension String: Identifiable {
    public var id: String { self }
}
