//
//  QRImageDecoder.swift
//  open2fa
//
//  Reads a QR code from an image (file, clipboard, drop): the Mac has no camera to scan with.
//

import Foundation
import CoreImage
import UIKit

enum QRImageDecoder {
    static func decode(_ image: UIImage) -> [String] {
        guard let ciImage = image.ciImage ?? image.cgImage.map({ CIImage(cgImage: $0) }) else { return [] }
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        let features = detector?.features(in: ciImage) ?? []
        return features.compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }

    static func decode(data: Data) -> [String] {
        guard let image = UIImage(data: data) else { return [] }
        return decode(image)
    }

    /// Rendering used for export and tests.
    static func render(_ text: String, size: CGFloat = 400) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("H", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scale = size / output.extent.width
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
