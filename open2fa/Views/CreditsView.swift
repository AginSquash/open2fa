//
//  CreditsView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 29.04.2021.
//  Copyright © 2021 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI

struct CreditsView: View {
    var body: some View {
        Form {
            Section(header: Text("License")) {
                Text("Copyright (C) 2024 Vladislav Vrublevsky vladislav.vrublevsky@gmail.com")
                Text("This software is provided 'as-is', without any express or implied warranty.")
                Text("In no event will the authors be held liable for any damages arising from the use of this software.")
                VStack(alignment: .leading) {
                    Text("Source code is available on GitHub:")
                    creditLink("(https://github.com/AginSquash/open2fa)", "https://github.com/AginSquash/open2fa")
                }
            }
            
            Section(header: Text("Privacy Policy")) {
                VStack(alignment: .leading, content: {
                    Text("In short: we do not collect or share any information.")
                    creditLink("(https://aginsquash.github.io/open2fa/about/privacy-policy)", "https://aginsquash.github.io/open2fa/about/privacy-policy")
                })
            }
            
            Section(header: Text("Acknowledgements")) {
                VStack(alignment: .leading) {
                    Text("CryptoSwift - Crypto related functions and helpers for Swift")
                    creditLink("(https://github.com/krzyzanowskim/CryptoSwift)", "https://github.com/krzyzanowskim/CryptoSwift")
                }
                VStack(alignment: .leading) {
                    Text("CodeScanner - SwiftUI framework for scan QR codes and barcodes")
                    creditLink("(https://github.com/twostraws/CodeScanner)", "https://github.com/twostraws/CodeScanner")
                }
            }
            
            Section(header: Text("Notes")) {
                VStack(alignment: .leading) {
                    Text("This product includes software developed by the \"Marcin Krzyzanowski\"")
                    creditLink("(http://krzyzanowskim.com/)", "http://krzyzanowskim.com/")
                }
            }
        }
        .navigationBarTitle("Credits", displayMode: .inline)
    }
}

@ViewBuilder
private func creditLink(_ title: String, _ raw: String) -> some View {
    if let url = URL(string: raw) {
        Link(title, destination: url)
    }
}

struct CreditsView_Previews: PreviewProvider {
    static var previews: some View {
        CreditsView()
    }
}
