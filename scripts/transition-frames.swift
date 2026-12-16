// Sample the synthetic scanner transition without any third-party video tools.
import AVFoundation
import Foundation

struct Frame: Encodable {
    let time: Double
    var dark = 0
    var upperWhite = 0
    var lowerWhite = 0
    var lowerDark = 0

    init?(_ sample: CMSampleBuffer) {
        guard let image = CMSampleBufferGetImageBuffer(sample),
              CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(image)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let width = CVPixelBufferGetWidth(image)
        let height = CVPixelBufferGetHeight(image)
        let stride = CVPixelBufferGetBytesPerRow(image)
        time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        // A 10 × 20 grid, with 70 samples in the lower 35% of the screen.
        // The light canvas is gray (242, 242, 244). A blank sheet is white
        // with a few levels of compression noise. Skip the status bar for white.
        for row in 0..<20 {
            let line = base + (height * (row * 5 + 2) / 100) * stride
            for col in 0..<10 {
                let pixel = line + (width * (col * 10 + 5) / 100) * 4
                let brightest = max(pixel[0], pixel[1], pixel[2])
                if brightest < 27 { dark += 1 }
                if row >= 13 && brightest < 80 { lowerDark += 1 }
                if min(pixel[0], pixel[1], pixel[2]) >= 250 {
                    if row >= 13 { lowerWhite += 1 }
                    else if row >= 2 { upperWhite += 1 }
                }
            }
        }
    }
}

func frames(in url: URL) async throws -> [Frame] {
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { return [] }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ])
    var result = [Frame]()
    if #available(macOS 26, *) {
        let provider = reader.outputProvider(for: output)
        try reader.start()
        while let sample = try await provider.next() {
            if let frame = sample.withUnsafeSampleBuffer({ Frame($0) }) { result.append(frame) }
        }
    } else {
        reader.add(output)
        guard reader.startReading() else { return [] }
        while let sample = output.copyNextSampleBuffer() {
            if let frame = Frame(sample) { result.append(frame) }
        }
    }
    guard reader.status == .completed else { return [] }
    return result
}

do {
    let result = try await frames(in: URL(fileURLWithPath: CommandLine.arguments[1]))
    FileHandle.standardOutput.write(try JSONEncoder().encode(result))
} catch {
    FileHandle.standardError.write(Data(error.localizedDescription.utf8))
    exit(1)
}
