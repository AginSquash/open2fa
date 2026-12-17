#if !targetEnvironment(macCatalyst)
import UIKit
import XCTest

/// Read a small central patch in the screenshot's sRGB color space.
func sampledRGB(_ image: CGImage, at x: CGFloat) throws -> [UInt8] {
    let rect = CGRect(x: CGFloat(image.width) * x - 1.5, y: CGFloat(image.height) * 0.5 - 1.5,
                      width: 3, height: 3)
    let patch = try XCTUnwrap(image.cropping(to: rect))
    let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                         bytesPerRow: 4, space: space,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(patch, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return try withExtendedLifetime(context) {
        Array(UnsafeBufferPointer(start: try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self), count: 3))
    }
}

/// Sample either side of the glyph, clear of the border and the shadow.
/// These are the light and dark sRGB values from CalmSurface.colorset.
@MainActor
func assertOpaqueSurface(_ button: XCUIElement, dark: Bool,
                         file: StaticString = #filePath, line: UInt = #line) throws {
    let image = try XCTUnwrap(button.screenshot().image.cgImage)
    let target: [UInt8] = dark ? [23, 23, 27] : [255, 255, 255]
    for location in [0.15, 0.85] {
        let rgb = try sampledRGB(image, at: location)
        for channel in 0..<3 {
            XCTAssertEqual(Int(rgb[channel]), Int(target[channel]), accuracy: 3,
                           "\(button.identifier) background \(rgb), expected \(target)", file: file, line: line)
        }
    }
}

/// UIKit reports clipping at larger sizes for even short, fully visible
/// single-line inputs. Check the actual unmasked value and its rendered area
/// with the same fonts as CalmTextField and ManualEntryView at the audit size.
@MainActor
func fitsRenderedInput(_ issue: XCUIAccessibilityAuditIssue, values: [String: String]) -> Bool {
    guard issue.auditType == .textClipped, let field = issue.element, field.elementType == .textField,
          let value = values[field.identifier], !value.isEmpty, field.value as? String == value,
          field.isHittable, let image = field.screenshot().image.cgImage else { return false }
    let font: UIFont
    switch field.identifier {
    case A11y.addSecret:
        font = .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize,
                                     weight: .medium)
    case A11y.loginPassword, A11y.loginConfirm:
        font = .preferredFont(forTextStyle: .body)
    default:
        return false
    }
    let required = (value as NSString).size(withAttributes: [.font: font])
    let bounds = field.frame.size
    guard required.width <= bounds.width, required.height <= bounds.height else { return false }
    let scale = CGFloat(image.width) / bounds.width
    let rect = CGRect(x: 0, y: (CGFloat(image.height) - required.height * scale) / 2,
                      width: required.width * scale, height: required.height * scale)
    guard let text = image.cropping(to: rect.integral), let ratio = contrastRatio(text) else { return false }
    print("Input \(field.identifier) requires \(required) available \(bounds) contrast \(String(format: "%.2f", ratio))")
    return ratio >= 4.5
}

/// iOS 26 and 27 flag some plain labels and system glass toolbar items even
/// with white glyphs on a nearly black surface. Measure their rendered pixels.
/// Other controls, other issues and unreadable images still fail the audit.
@MainActor
func passesRenderedContrastCheck(_ issue: XCUIAccessibilityAuditIssue, manualEntry: Bool = false, expiringRow: Bool = false) -> Bool {
    guard issue.auditType == .contrast, let element = issue.element else { return false }
    let label = element.label
    let row = ["Change password", "Backup", "Import"].contains(label)
    let otpKind = manualEntry && ["TOTP", "HOTP", "Steam Guard"].contains(label)
    switch element.elementType {
    case .staticText:
        let digits = expiringRow && label.range(of: #"^\d{3} \d{3}$"#, options: .regularExpression) != nil
        let heading = ["Account", "Tags", "Parameters", "Security", "Settings", "Session timeout", "Current password",
                       "Postponed iCloud conflicts"].contains(label)
        guard row || digits || heading
                || label.range(of: #"^([1-9]|[12][0-9]|30) s$"#, options: .regularExpression) != nil else { return false }
    case .button:
        guard element.isEnabled, ["Close", "Cancel", "Decide later", "From Photos", "Enter key manually"].contains(label)
                || [A11y.editPickIcon, A11y.editSave, A11y.addSubmit].contains(element.identifier)
                || otpKind else { return false }
    default:
        return false
    }
    guard var image = element.screenshot().image.cgImage else { return false }
    if element.elementType == .button {
        // Keep the surrounding sheet and rounded corners out of the sample.
        let style: UIFont.TextStyle = otpKind || element.identifier == A11y.editPickIcon ? .footnote : .body
        let size = (label as NSString).size(withAttributes: [.font: UIFont.preferredFont(forTextStyle: style)])
        let scale = CGFloat(image.width) / element.frame.width
        let rect = CGRect(x: (CGFloat(image.width) - size.width * scale) / 2,
                          y: (CGFloat(image.height) - size.height * scale) / 2,
                          width: size.width * scale, height: size.height * scale)
        guard let text = image.cropping(to: rect.integral) else { return false }
        image = text
    } else if row && element.frame.height > 44 {
        // The accessibility frame spans the whole navigation row on SE.
        // Match SettingsView's 16pt inset + 32pt icon + 12pt gap, excluding
        // the icon, chevron and whitespace when sampling the text.
        let scale = CGFloat(image.width) / element.frame.width
        let size = (label as NSString).size(withAttributes: [.font: UIFont.preferredFont(forTextStyle: .body)])
        let rect = CGRect(x: 60 * scale, y: (CGFloat(image.height) - size.height * scale) / 2,
                          width: size.width * scale, height: size.height * scale)
        guard let text = image.cropping(to: rect.integral) else { return false }
        image = text
    }
    guard let ratio = contrastRatio(image) else { return false }
    print("Rendered contrast \(label) \(String(format: "%.2f", ratio))")
    return ratio >= 4.5
}

/// The service badge is decorative and deliberately hidden from VoiceOver.
/// Inspect only its central 30 points, leaving the title and border out.
@MainActor
func assertVisibleServiceBadge(in code: XCUIElement,
                               file: StaticString = #filePath, line: UInt = #line) throws {
    let image = try XCTUnwrap(code.screenshot().image.cgImage, file: file, line: line)
    let scale = CGFloat(image.width) / code.frame.width
    let region = CGRect(x: 4 * scale, y: CGFloat(image.height) / 2 - 15 * scale,
                        width: 30 * scale, height: 30 * scale)
    let badge = try XCTUnwrap(image.cropping(to: region.integral), file: file, line: line)
    let ratio = try XCTUnwrap(contrastRatio(badge), file: file, line: line)
    XCTAssertGreaterThanOrEqual(ratio, 3, "Missing or indistinct badge in \(code.identifier)",
                                file: file, line: line)
}

/// The accessibility frame includes the label. Sample a strip through the
/// thumb and track, inside the rounded ends of both 51pt and 63pt switches.
@MainActor
func assertSwitchThumbContrast(in row: XCUIElement,
                               file: StaticString = #filePath, line: UInt = #line) throws {
    let image = try XCTUnwrap(row.screenshot().image.cgImage, file: file, line: line)
    let scale = CGFloat(image.width) / row.frame.width
    let strip = CGRect(x: CGFloat(image.width) - 48 * scale, y: CGFloat(image.height) / 2 - 5 * scale,
                       width: 44 * scale, height: 10 * scale)
    let sample = try XCTUnwrap(image.cropping(to: strip.integral), file: file, line: line)
    let ratio = try XCTUnwrap(contrastRatio(sample), file: file, line: line)
    XCTAssertGreaterThanOrEqual(ratio, 3, "Switch thumb blends into the track", file: file, line: line)
}

/// On a split preview check both halves of the instruction independently.
/// Otherwise the camera itself could satisfy a contrast check for the text.
/// The median represents the background behind the glyphs.
@MainActor
func assertRenderedContrast(_ element: XCUIElement, minimum: Double,
                            checkBothSides: Bool = false,
                            file: StaticString = #filePath, line: UInt = #line) throws {
    let image = try XCTUnwrap(element.screenshot().image.cgImage)
    let width = checkBothSides ? image.width / 2 : image.width
    var backgrounds = [Double]()
    for offset in checkBothSides ? [0, width] : [0] {
        let rect = CGRect(x: offset, y: 0, width: width, height: image.height)
        // Stay inside rounded controls. Pixels beyond the corners belong
        // to the screen behind the button, and can inflate its contrast.
        let margin = element.elementType == .button ? ceil(min(rect.width, rect.height) * 0.17) : 2
        let sample = try XCTUnwrap(image.cropping(to: rect.insetBy(dx: margin, dy: margin)))
        let values = try XCTUnwrap(luminances(sample))
        let background = values[values.count / 2]
        let trim = values.count / 50
        let ratio = max((background + 0.05) / (values[trim] + 0.05),
                        (values[values.count - 1 - trim] + 0.05) / (background + 0.05))
        print("Rendered contrast \(element.label) \(ratio)")
        XCTAssertGreaterThanOrEqual(ratio, minimum, element.label, file: file, line: line)
        backgrounds.append(background)
    }
    if checkBothSides, let first = backgrounds.first, let last = backgrounds.last {
        XCTAssertEqual(first, last, accuracy: 0.005, "Preview shows through the instruction", file: file, line: line)
    }
}

/// Locate the cutout on the white half of the image, then measure across
/// the two horizontal portions of the guide. The camera background itself
/// is outside the measurement. Each corner has a 22–28 pt straight segment.
func assertScannerGuide(_ image: CGImage, screenWidth: CGFloat,
                        file: StaticString = #filePath, line: UInt = #line) throws {
    let width = image.width
    let height = image.height
    let scale = Int((CGFloat(width) / screenWidth).rounded())
    XCTAssertGreaterThan(scale, 0)
    let row = try XCTUnwrap(image.cropping(to: CGRect(x: 0, y: height / 2, width: width, height: 1)))
    let horizontal = try XCTUnwrap(luminances(row, sorted: false))
    let start = try XCTUnwrap(horizontal.prefix(width * 2 / 5).lastIndex { $0 < 0.95 })
    let cross = CGRect(x: start + 25 * scale, y: 0, width: 1, height: height)
    let column = try XCTUnwrap(image.cropping(to: cross))
    let vertical = try XCTUnwrap(luminances(column, sorted: false))
    // Start in the white opening and walk toward each corner in turn.
    for direction in [-1, 1] {
        let indices = stride(from: height / 2, to: direction < 0 ? 0 : height, by: direction)
        let samples = indices.lazy.map { vertical[$0] }.drop(while: { $0 >= 0.95 })
        let edge = Array(samples.prefix(9 * scale))
        // The middle of the four-point stroke is three points from the opening.
        let stroke = try XCTUnwrap(edge.dropFirst(3 * scale).first)
        let border = try XCTUnwrap(edge.min())
        XCTAssertGreaterThanOrEqual((stroke + 0.05) / (border + 0.05), 3,
                                    "Viewfinder corner is lost on white", file: file, line: line)
    }
}

private func luminances(_ image: CGImage, sorted: Bool = true) -> [Double]? {
    let width = image.width
    let height = image.height
    guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let linear = (0...255).map { value -> Double in
        let c = Double(value) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    let luminances = withExtendedLifetime(context) {
        stride(from: 0, to: width * height * 4, by: 4).map { i in
            let r = linear[Int(pixels[i])]
            let g = linear[Int(pixels[i + 1])]
            let b = linear[Int(pixels[i + 2])]
            return 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
    }
    return sorted ? luminances.sorted() : luminances
}

private func contrastRatio(_ image: CGImage) -> Double? {
    luminances(image).map(contrastRatio)
}

private func contrastRatio(_ luminances: [Double]) -> Double {
    // Ignore isolated pixels. Both glyphs and background must occupy at least 2%.
    let trim = luminances.count / 50
    return (luminances[luminances.count - 1 - trim] + 0.05) / (luminances[trim] + 0.05)
}
#endif
