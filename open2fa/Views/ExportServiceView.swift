//
//  ExportServiceView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 11.04.2022.
//  Copyright © 2022 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI

struct ExportServiceView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    
    var serviceUUID: String
    var authorization: SettingsModel.SecretAuthorization?
    
    @State private var secret: String = ""
    @State private var QRImage: Image?
    @State private var readFailed = false
    @State private var qrError: String?
    @Binding var isCloseExport: Bool
    
    var verticalPadding: CGFloat {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        return -20
        #endif
        return 0
    }
    
    var body: some View {
        GeometryReader { geometry in
            NavigationStack {
                Form {
                    Section(header: Text("Your secret code").font(.callout)) {
                        HStack {
                            if readFailed {
                                Text(VaultUnlockError.needsRecovery.userFacingMessage)
                            } else {
                                Text(secret)
                            }
                            Spacer()
                            Button(action: {
                                guard let account = try? authorizedAccount() else { return }
                                SensitivePasteboard.copy(account.secret.base32EncodedString)
                            }, label: {
                                Image(systemName: "doc.on.doc")
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 18)
                            })
                        }
                    }
                    Section(header: Text("QR code")) {
                        HStack {
                            Spacer()
                            if let QRImage {
                                QRImage
                                    .resizable()
                                    .scaledToFit()
                                    .frame(height: geometry.size.height/2, alignment: .center)
                                    .padding(.vertical, verticalPadding)
                            } else if let qrError {
                                Text(qrError)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                        }
                    }
                }
                .navigationTitle(Text("Exporting an Account"))
                .onAppear(perform: startup)
                .toolbar(content: {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button(action: {
                            self.isCloseExport = true
                            dismiss()
                        }, label: {
                            Text("Close")
                        })
                    }
                })
            }
        }
    }
    
    private func authorizedAccount() throws -> AccountData {
        guard let settings = app.settings, let authorization else { throw AccountEditorError.locked }
        return try settings.revealSecret(id: serviceUUID, authorization: authorization)
    }

    func startup() {
        do {
            let account = try authorizedAccount()
            readFailed = false
            secret = account.secret.base32EncodedString
            getQRCode(cs: account)
        } catch {
            secret = ""
            QRImage = nil
            readFailed = true
        }
    }
    
    func getQRCode(cs: AccountData) {
        let otpURL = OTPAuthURL(name: cs.name, issuer: cs.issuer, secret: cs.secret.base32EncodedString,
                                    digits: cs.digits, period: cs.period, algorithm: cs.algorithm,
                                    type: cs.type, counter: cs.counter, steam: cs.steam)
        let exportText: String
        do { exportText = try otpURL.uri } catch {
            qrError = error.localizedDescription
            QRImage = nil
            return
        }
        guard let image = QRImageEncoder.image(for: exportText, size: 500) else {
            qrError = String(localized: "Could not build the QR code")
            QRImage = nil
            return
        }
        qrError = nil
        self.QRImage = Image(uiImage: image)
    }

}

struct ExportServiceView_Previews: PreviewProvider {
    static var previews: some View {
        ExportServiceView(serviceUUID: "preview", isCloseExport: .constant(false)).environment(AppModel.preview())
    }
}
