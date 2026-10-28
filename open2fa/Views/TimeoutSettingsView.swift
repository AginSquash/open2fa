//
//  TimeoutSettingsView.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 03.06.2024.
//  Copyright © 2024 Vlad Vrublevsky. All rights reserved.
//

import SwiftUI

struct TimeoutSettingsView: View {
    @AppStorage(AppSettings.SettingsKeys.lockTimeout.rawValue) var lockTimeout: Double = 60.0
    
    var body: some View {
        Form {
            Section(header: Text("Session timeout")) {
                ForEach(AppSettings.possibleLockTimeout, id: \.self) { time in
                    HStack {
                        Text(time == 0.0 ? "Immediately" : (time >= 60 ? "\(Int(time / 60)) min." : "\(Int(time)) sec."))
                        Spacer()
                        if time == lockTimeout {
                            Image(systemName: "checkmark")
                                .renderingMode(.template)
                                .foregroundColor(.blue)
                        }
                    }
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("timeout.\(Int(time))")
                    .onTapGesture {
                        lockTimeout = time
                    }
                }
            }
        }
    }
}

#Preview {
    TimeoutSettingsView()
}
