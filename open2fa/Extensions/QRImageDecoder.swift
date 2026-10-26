//
//  QRImageDecoder.swift
//  open2fa
//
//  Reads a QR code from an image (file, clipboard, drop): the Mac has no camera to scan with.
//

import Foundation
import CoreImage
import UIKit

enum QRImageEncoder {
    /// Square QR as a bitmap. Nil when the filter or the bitmap context cannot be created.
    static func image(for text: String, size: CGFloat = 400) -> UIImage? {
        guard let payload = text.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(payload, forKey: "inputMessage")
        filter.setValue("H", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage, output.extent.width > 0 else { return nil }
        let scale = size / output.extent.width
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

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
        QRImageEncoder.image(for: text, size: size)
    }
}
