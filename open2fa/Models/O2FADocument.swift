//
//  O2FADocument.swift
//  open2fa
//
//  Created by Vlad Vrublevsky on 26.10.2020.
//  Copyright © 2020 Vlad Vrublevsky. All rights reserved.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let o2fa = UTType(exportedAs: "com.vladvrublevsky.open2fa.vault")
}

struct O2FADocument: FileDocument {
    static var readableContentTypes: [UTType] {
        [.o2fa]
    }
    
    let data: Data

    init(data: Data) throws {
        guard data.count <= BackupReader.byteLimit else { throw TransferError.tooLarge }
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        try self.init(data: data)
        _ = try JSONDecoder().decode(AccountsFileStruct.self, from: data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
