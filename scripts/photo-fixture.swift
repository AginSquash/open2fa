// Generate two known images for a disposable simulator. Counter 1 from RFC 4226
// has a known result (287082), independent of the test clock.
import CoreImage
import Foundation

guard CommandLine.arguments.count == 3 else {
    FileHandle.standardError.write(Data("Usage: swift photo-fixture.swift qr.png stripes.png\n".utf8))
    exit(2)
}

let uri = "otpauth://hotp/Album:alice?issuer=Album&secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&counter=1"
guard let filter = CIFilter(name: "CIQRCodeGenerator") else { fatalError("QR generator unavailable") }
filter.setValue(Data(uri.utf8), forKey: "inputMessage")
filter.setValue("H", forKey: "inputCorrectionLevel")
guard let output = filter.outputImage else { fatalError("Unable to render sample QR code") }
let image = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
let context = CIContext(options: [.useSoftwareRenderer: true])
try context.writePNGRepresentation(of: image, to: URL(fileURLWithPath: CommandLine.arguments[1]),
                                   format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())

// The three bands let the UI test distinguish the negative example from a
// loading placeholder or an unrelated photograph before tapping a thumbnail.
let stripes = [CIColor.red, .green, .blue].enumerated().reduce(CIImage.empty()) { result, item in
    let rect = CGRect(x: item.offset * 200, y: 0, width: 200, height: 600)
    return CIImage(color: item.element).cropped(to: rect).composited(over: result)
}
try context.writePNGRepresentation(of: stripes, to: URL(fileURLWithPath: CommandLine.arguments[2]),
                                   format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
