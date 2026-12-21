import CoreGraphics
import CoreText
import Foundation
import Vision
import VoiceCore

/// On-device text recognition with the Vision framework. Images never leave the process.
public enum TextRecognizer {
    /// Images wider than this are scaled down first to keep recognition time bounded.
    public static let maxPixelWidth = 2600

    public static func recognize(_ image: CGImage) throws -> [OCRLine] {
        let prepared = prepare(image)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: prepared, options: [:]).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.3 else { return nil }
            let box = observation.boundingBox // normalized, origin bottom-left
            return OCRLine(text: candidate.string, x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        }
    }

    /// Flattens transparency onto a contrasting background and limits the size.
    /// Overlay windows are mostly transparent; Vision needs a solid background behind the text.
    static func prepare(_ image: CGImage) -> CGImage {
        let hasAlpha = ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let scale = min(1, Double(maxPixelWidth) / Double(max(image.width, 1)))
        guard hasAlpha || scale < 1 else { return image }
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        let stats = ImageFingerprint.make(image)
        let gray: CGFloat = stats.meanOpaqueLuminance > 0.5 ? 0.08 : 0.96
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }
}

/// A cheap summary of an image, used to skip recognition when nothing on screen changed.
public struct ImageFingerprint: Equatable, Sendable {
    public var hash: UInt64
    /// No visible pixels at all (a fully transparent overlay window).
    public var isBlank: Bool
    /// Mean brightness (0...1) of the visible pixels.
    public var meanOpaqueLuminance: Double

    public static func make(_ image: CGImage) -> ImageFingerprint {
        let width = min(image.width, 256)
        let height = max(1, min(image.height, Int(Double(width) * Double(image.height) / Double(max(image.width, 1)))))
        guard width > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else {
            return ImageFingerprint(hash: 0, isBlank: true, meanOpaqueLuminance: 0)
        }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var hash: UInt64 = 0xcbf29ce484222325
        var opaque = 0
        var luminance = 0.0
        for i in stride(from: 0, to: width * height * 4, by: 4) {
            let r = bytes[i], g = bytes[i + 1], b = bytes[i + 2], a = bytes[i + 3]
            hash = (hash ^ UInt64(r)) &* 0x100000001b3
            hash = (hash ^ UInt64(g)) &* 0x100000001b3
            hash = (hash ^ UInt64(b)) &* 0x100000001b3
            hash = (hash ^ UInt64(a)) &* 0x100000001b3
            if a > 16 {
                opaque += 1
                // Premultiplied values: divide by alpha to recover the colour.
                luminance += (0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b)) / Double(a)
            }
        }
        return ImageFingerprint(hash: hash, isBlank: opaque == 0, meanOpaqueLuminance: opaque == 0 ? 0 : luminance / Double(opaque))
    }
}

/// Draws fixed strings into an image. Used by the tests and the self-test so that no real screen
/// content is ever needed to exercise capture and recognition.
public enum SyntheticText {
    public static func image(paragraphs: [[String]], fontSize: CGFloat = 30, width: Int = 900,
                             foreground: CGColor = CGColor(gray: 0.05, alpha: 1),
                             background: CGColor? = CGColor(gray: 1, alpha: 1)) -> CGImage {
        let lineHeight = fontSize * 1.3, paragraphGap = fontSize * 1.6, margin = fontSize
        let lineCount = paragraphs.reduce(0) { $0 + $1.count }
        let height = Int(margin * 2 + CGFloat(lineCount) * lineHeight + CGFloat(max(paragraphs.count - 1, 0)) * paragraphGap) + 1
        let context = CGContext(data: nil, width: width, height: max(height, Int(fontSize * 4)), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        if let background {
            context.setFillColor(background)
            context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        }
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        var y = CGFloat(context.height) - margin - fontSize
        for paragraph in paragraphs {
            for line in paragraph {
                let attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: foreground]
                let attributed = CFAttributedStringCreate(nil, line as CFString, attributes as CFDictionary)!
                context.textPosition = CGPoint(x: margin, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
                y -= lineHeight
            }
            y -= paragraphGap
        }
        return context.makeImage()!
    }
}
